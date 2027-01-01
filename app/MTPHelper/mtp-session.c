/*
 * mtp-session: part of Bamboo Files. Opens one Android phone over MTP and answers Bamboo's
 * requests on stdin/stdout, so Bamboo can browse the phone without macFUSE. See DESIGN.md,
 * "Phones without macFUSE".
 *
 *   mtp-session [--bus N --address M]     (libusb bus number and device address; without
 *                                          them the first MTP device is opened)
 *   mtp-session --list                    prints "d <bus> <address> <vendor> <product>" lines
 *
 * Protocol: one request per line, fields separated by TAB, every field escaped with % for
 * %, TAB, CR and LF (%25 %09 %0D %0A). Paths are "/<storage name>/<folder>/<file>".
 *
 *   storages                 -> s <name> <free bytes> <capacity bytes> ... ok
 *   list <path>              -> e <name> <d|f> <size> <mtime> ... ok
 *   stat <path>              -> e <name> <d|f> <size> <mtime> ok
 *   mkdir <path>             -> ok
 *   touch <path>             -> ok              (new empty file)
 *   rm <path>                -> ok              (folders with their contents)
 *   rmdir <path>             -> ok              (a folder with nothing in it; otherwise err notempty)
 *   mv <from> <to>           -> ok              (rename and/or move)
 *   get <path> <local file>  -> p <bytes> ... ok
 *   thumb <path> <local file> -> t <bytes> <milliseconds> ok   (the thumbnail the phone keeps
 *                                for a picture: raw bytes written to the file as the phone
 *                                sent them; the helper never looks inside, Bamboo's decoder does)
 *   range <path> <offset> <length> <local file> -> t <bytes> <milliseconds> ok   (BAM-101: at
 *                                most `length` bytes of the file from `offset`, written to the
 *                                local file; for the parts of a video the decoder asks for. The
 *                                helper never reads past the end of the file (a Samsung phone
 *                                hangs on that): an offset at or after the end gives 0 bytes, the
 *                                length is cut to the file's end and to MAX_RANGE. The phone may
 *                                send less than asked, so the caller goes by the bytes reported.
 *                                Offsets are 64 bit; a phone that has only the 32 bit operation
 *                                answers err nooffset64 for an offset of 4 GiB or more, and err
 *                                nopartial when it has no partial read at all)
 *   put <local file> <path>  -> p <bytes> ... ok (sent under a temporary name, then renamed,
 *                                                so an old file is replaced only on success)
 *   quit
 *
 * Errors: "err <code> <message>"; codes noent, exist, isdir, notdir, inval, io, cancel, case (mkdir,
 * touch, mv, put: an item whose name differs only in upper and lower case is there; the message is its name),
 * nomove (mv: the phone does not move this object; it is where it was, under its old name, and can be
 * copied instead), left (mv: it broke off in between; the message is the name the item has now),
 * notempty (rmdir: the folder has something in it, all of it is still there),
 * nothumb (the phone answered that it has no thumbnail for this object), nopartial, nooffset64
 * (range only, see above). Any other failure of
 * a thumb request is io: it may pass, so it must not be remembered as "has none".
 * At start the helper prints "ready <product> <serial>" or "err <code> <message>" and exits.
 * If the phone is gone it prints "err gone <message>" and exits with status 3; a third field is the
 * name an item was left under in the middle of a mv.
 * SIGUSR1 cancels the running get or put.
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <CoreFoundation/CoreFoundation.h>
#include <libmtp.h>
#include "ptp.h"
#include "mtp-batch.h"

#define ROOT 0xFFFFFFFFu
#define MAX_STORAGES 16
#define MAX_CACHE 128
/* The most one range request reads; the app asks for less, a bigger ask is cut. */
#define MAX_RANGE (4u << 20)

static LIBMTP_mtpdevice_t *g_dev;
static volatile sig_atomic_t g_cancel;
/* Bamboo's channel. stdout itself goes to stderr, because libmtp prints its own messages
 * ("Device 0 (VID=...) is a ...") there. */
static FILE *g_out;

/* ---------- output ------------------------------------------------------------------ */

static void put_field(const char *s)
{
    for (; *s; s++) {
        switch (*s) {
        case '%': fputs("%25", g_out); break;
        case '\t': fputs("%09", g_out); break;
        case '\n': fputs("%0A", g_out); break;
        case '\r': fputs("%0D", g_out); break;
        default: fputc(*s, g_out);
        }
    }
}

static void reply(const char *tag, int n, ...)
{
    va_list ap;
    fputs(tag, g_out);
    va_start(ap, n);
    for (int i = 0; i < n; i++) {
        fputc('\t', g_out);
        put_field(va_arg(ap, const char *));
    }
    va_end(ap);
    fputc('\n', g_out);
    fflush(g_out);
}

static void ok(void) { reply("ok", 0); }
static void err(const char *code, const char *msg) { reply("err", 2, code, msg); }

static void entry(const char *name, int folder, uint64_t size, time_t mtime)
{
    char sz[24], mt[24];
    snprintf(sz, sizeof sz, "%llu", (unsigned long long) size);
    snprintf(mt, sizeof mt, "%lld", (long long) mtime);
    reply("e", 4, name, folder ? "d" : "f", sz, mt);
}

/* ---------- input ------------------------------------------------------------------- */

static int hexval(char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    return -1;
}

/* Splits a request line in place into at most `max` unescaped fields. */
static int split(char *line, char **f, int max)
{
    int n = 0;
    char *p = line;
    while (n < max) {
        f[n++] = p;
        char *w = p;
        while (*p && *p != '\t') {
            if (*p == '%' && hexval(p[1]) >= 0 && hexval(p[2]) >= 0) {
                *w++ = (char) (hexval(p[1]) * 16 + hexval(p[2]));
                p += 3;
            } else {
                *w++ = *p++;
            }
        }
        int more = *p == '\t';
        *w = 0;
        if (!more) break;
        p++;
    }
    return n;
}

/* ---------- storages ---------------------------------------------------------------- */

typedef struct {
    uint32_t id;
    char name[128];
    uint64_t free, capacity;
} storage_t;

static storage_t g_st[MAX_STORAGES];
static int g_nst;

static void load_storages(void)
{
    g_nst = 0;
    LIBMTP_Clear_Errorstack(g_dev);
    if (LIBMTP_Get_Storage(g_dev, LIBMTP_STORAGE_SORTBY_NOTSORTED) < 0) {
        LIBMTP_Clear_Errorstack(g_dev);
        return;
    }
    for (LIBMTP_devicestorage_t *s = g_dev->storage; s && g_nst < MAX_STORAGES; s = s->next) {
        storage_t *t = &g_st[g_nst];
        const char *base = s->StorageDescription && *s->StorageDescription ? s->StorageDescription
            : s->VolumeIdentifier && *s->VolumeIdentifier ? s->VolumeIdentifier : "Storage";
        snprintf(t->name, sizeof t->name, "%s", base);
        for (char *c = t->name; *c; c++)
            if (*c == '/') *c = '-';
        /* Two storages with the same name ("SD card" twice) get a number. */
        for (int k = 2;; k++) {
            int clash = 0;
            for (int i = 0; i < g_nst; i++)
                if (!strcmp(g_st[i].name, t->name)) clash = 1;
            if (!clash) break;
            snprintf(t->name, sizeof t->name, "%s %d", base, k);
        }
        t->id = s->id;
        t->free = s->FreeSpaceInBytes;
        t->capacity = s->MaxCapacity;
        g_nst++;
    }
}

/* ---------- folder cache ------------------------------------------------------------ */

typedef struct {
    uint32_t storage, parent;
    smtpfs_entry_t *e;
    int n;
    uint64_t at;           /* when it was read */
} folder_t;

/* A question that decides whether something is written over ("is the name taken", "is it still the
 * same") may be answered by a listing this old, no older: the person may have saved a file or taken a
 * picture on the phone since (#106). Two seconds, so that a question and the request that follows it
 * share one listing. */
#ifndef GUARD_AGE_MS
#define GUARD_AGE_MS 2000
#endif
enum { CACHED = 0, FRESH = 1, GUARD = 2 };
static uint64_t now_ms(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000000; }
static int aged(uint64_t since) { return now_ms() - since >= GUARD_AGE_MS; }

static folder_t g_cache[MAX_CACHE];
static int g_ncache;

static void cache_clear(void)
{
    for (int i = 0; i < g_ncache; i++)
        smtpfs_free_entries(g_cache[i].e, g_cache[i].n);
    g_ncache = 0;
}

static void cache_drop(uint32_t storage, uint32_t parent)
{
    for (int i = 0; i < g_ncache; i++) {
        if (g_cache[i].storage == storage && g_cache[i].parent == parent) {
            smtpfs_free_entries(g_cache[i].e, g_cache[i].n);
            g_cache[i] = g_cache[--g_ncache];
            return;
        }
    }
}

/* The children of a folder, from the phone (FRESH) or from the cache, for GUARD only from a new enough
 * one. NULL on error. */
static folder_t *children(uint32_t storage, uint32_t parent, int fresh)
{
    for (int i = 0; fresh != FRESH && i < g_ncache; i++)
        if (g_cache[i].storage == storage && g_cache[i].parent == parent) {
            if (fresh == CACHED || !aged(g_cache[i].at)) return &g_cache[i];
            break;
        }
    cache_drop(storage, parent);

    smtpfs_entry_t *e = NULL;
    int n = 0;
    if (parent == ROOT || smtpfs_list_children_batched(g_dev, storage, parent, &e, &n) != 0) {
        /* The slow, safe way: one request per object. */
        LIBMTP_Clear_Errorstack(g_dev);
        LIBMTP_file_t *list = LIBMTP_Get_Files_And_Folders(g_dev, storage, parent);
        if (!list && LIBMTP_Get_Errorstack(g_dev)) {
            LIBMTP_Clear_Errorstack(g_dev);
            return NULL;
        }
        int cap = 0;
        for (LIBMTP_file_t *f = list; f; f = f->next) cap++;
        e = calloc((size_t) (cap ? cap : 1), sizeof *e);
        n = 0;
        for (LIBMTP_file_t *f = list; f; f = f->next) {
            e[n].handle = f->item_id;
            e[n].name = strdup(f->filename ? f->filename : "");
            e[n].size = f->filesize;
            e[n].mtime = f->modificationdate;
            e[n].is_folder = f->filetype == LIBMTP_FILETYPE_FOLDER;
            n++;
        }
        while (list) {
            LIBMTP_file_t *next = list->next;
            LIBMTP_destroy_file_t(list);
            list = next;
        }
    }
    if (g_ncache == MAX_CACHE)
        cache_clear();
    folder_t *c = &g_cache[g_ncache++];
    c->storage = storage;
    c->parent = parent;
    c->e = e;
    c->n = n;
    c->at = now_ms();
    return c;
}

static smtpfs_entry_t *find(folder_t *f, const char *name)
{
    for (int i = 0; i < f->n; i++)
        if (!strcmp(f->e[i].name, name)) return &f->e[i];
    return NULL;
}

/* Android's storage takes "foto.jpg" and "foto.JPG" for one name, and a rename there replaces what
 * has the name already (#5). An object whose name differs from `name` only in upper and lower case
 * (or in how an accent is written); never the object `self`, whose own case may be changed. */
static smtpfs_entry_t *find_other_case(folder_t *f, const char *name, uint32_t self)
{
    CFStringRef want = CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
    smtpfs_entry_t *hit = NULL;
    for (int i = 0; i < f->n && !hit; i++) {
        if (f->e[i].handle == self) continue;
        CFStringRef have = want ? CFStringCreateWithCString(NULL, f->e[i].name, kCFStringEncodingUTF8) : NULL;
        int same = have ? CFStringCompare(want, have, kCFCompareCaseInsensitive | kCFCompareNonliteral) == kCFCompareEqualTo
                        : strcasecmp(name, f->e[i].name) == 0;
        if (have) CFRelease(have);
        if (same) hit = &f->e[i];
    }
    if (want) CFRelease(want);
    return hit;
}

/* ---------- paths ------------------------------------------------------------------- */

typedef struct {
    int storage_index;     /* -1 = the phone itself ("/") */
    uint32_t storage;
    uint32_t parent;       /* folder holding the object */
    uint32_t handle;       /* ROOT for a storage */
    int folder;
    int exists;
    char name[512];        /* last component */
    uint64_t size;
    time_t mtime;
} place_t;

/* Resolves a path. Returns 0, or -1 with *code set ("noent", "notdir", "inval", "io").
 * With `want_parent`, a missing last component is fine: exists = 0 and parent is set. With `how` GUARD
 * the last folder is read again when what is known of it is old. */
static int resolve(const char *path, place_t *p, int want_parent, int how, const char **code)
{
    memset(p, 0, sizeof *p);
    p->storage_index = -1;
    p->folder = 1;
    p->exists = 1;
    if (path[0] != '/') { *code = "inval"; return -1; }

    char buf[4096];
    snprintf(buf, sizeof buf, "%s", path);
    char *parts[256];
    int np = 0;
    for (char *t = strtok(buf, "/"); t && np < 256; t = strtok(NULL, "/"))
        parts[np++] = t;
    if (np == 0) return 0;

    if (g_nst == 0) load_storages();
    for (int i = 0; i < g_nst; i++)
        if (!strcmp(g_st[i].name, parts[0])) p->storage_index = i;
    if (p->storage_index < 0) { *code = "noent"; return -1; }
    p->storage = g_st[p->storage_index].id;
    p->handle = ROOT;
    p->parent = ROOT;
    snprintf(p->name, sizeof p->name, "%s", parts[0]);

    for (int i = 1; i < np; i++) {
        if (!p->folder) { *code = "notdir"; return -1; }
        int last = i == np - 1;
        for (int k = 0; last && how == GUARD && k < g_ncache; k++) {
            if (g_cache[k].storage != p->storage || g_cache[k].parent != p->handle || !aged(g_cache[k].at)) continue;
            /* libmtp keeps the size and the date of an object too, where a folder is not listed in one go. */
            smtpfs_entry_t *old = find(&g_cache[k], parts[i]);
            if (old) ptp_remove_object_from_cache((PTPParams *) g_dev->params, old->handle);
        }
        folder_t *f = children(p->storage, p->handle, last ? how : CACHED);
        if (!f) { *code = "io"; return -1; }
        smtpfs_entry_t *e = find(f, parts[i]);
        if (!e) {
            /* Not there, as far as is known. */
            f = children(p->storage, p->handle, GUARD);
            if (!f) { *code = "io"; return -1; }
            e = find(f, parts[i]);
        }
        p->parent = p->handle;
        snprintf(p->name, sizeof p->name, "%s", parts[i]);
        if (!e) {
            if (want_parent && i == np - 1) {
                p->exists = 0;
                p->folder = 0;
                p->handle = 0;
                return 0;
            }
            *code = "noent";
            return -1;
        }
        p->handle = e->handle;
        p->folder = e->is_folder;
        p->size = e->size;
        p->mtime = e->mtime;
    }
    return 0;
}

/* After a failed request: if the phone no longer answers, say so and quit. */
static void check_alive(void)
{
    LIBMTP_Clear_Errorstack(g_dev);
    if (LIBMTP_Get_Storage(g_dev, LIBMTP_STORAGE_SORTBY_NOTSORTED) < 0) {
        err("gone", "The phone is no longer connected.");
        exit(3);
    }
    LIBMTP_Clear_Errorstack(g_dev);
}

static void fail(const char *code, const char *msg)
{
    if (!strcmp(code, "io") || !strcmp(code, "nomove")) check_alive();
    err(code, msg);
}

/* For a new name (p from resolve with want_parent, p->exists = 0): 1, and the request is answered,
 * when an object has it in other upper and lower case. Only for destinations: a request for an
 * object that is there goes by its exact name. */
static int taken_in_other_case(const place_t *p, uint32_t self)
{
    folder_t *f = children(p->storage, p->parent, 0);
    if (!f) { fail("io", "Could not read the folder."); return 1; }
    smtpfs_entry_t *e = find_other_case(f, p->name, self);
    if (!e) return 0;
    err("case", e->name);
    return 1;
}

/* ---------- requests ---------------------------------------------------------------- */

static void do_storages(void)
{
    load_storages();
    for (int i = 0; i < g_nst; i++) {
        char fr[24], cp[24];
        snprintf(fr, sizeof fr, "%llu", (unsigned long long) g_st[i].free);
        snprintf(cp, sizeof cp, "%llu", (unsigned long long) g_st[i].capacity);
        reply("s", 3, g_st[i].name, fr, cp);
    }
    ok();
}

static void do_list(const char *path)
{
    place_t p;
    const char *code;
    if (strcmp(path, "/") == 0) {
        load_storages();
        for (int i = 0; i < g_nst; i++) entry(g_st[i].name, 1, 0, 0);
        ok();
        return;
    }
    if (resolve(path, &p, 0, CACHED, &code)) { fail(code, path); return; }
    if (!p.folder) { err("notdir", path); return; }
    folder_t *f = children(p.storage, p.handle, 1);
    if (!f) { fail("io", "Could not read the folder."); return; }
    for (int i = 0; i < f->n; i++) entry(f->e[i].name, f->e[i].is_folder, f->e[i].size, f->e[i].mtime);
    ok();
}

static void do_stat(const char *path)
{
    place_t p;
    const char *code;
    if (resolve(path, &p, 0, GUARD, &code)) { fail(code, path); return; }
    entry(p.storage_index < 0 ? "/" : p.name, p.folder, p.size, p.mtime);
    ok();
}

static void do_mkdir(const char *path)
{
    place_t p;
    const char *code;
    if (resolve(path, &p, 1, GUARD, &code)) { fail(code, path); return; }
    if (p.exists) { err("exist", path); return; }
    if (taken_in_other_case(&p, 0)) return;
    char *name = strdup(p.name);
    /* The top of a storage is 0xFFFFFFFF here, as for a file; libmtp turns 0 into that only for files (#87). */
    LIBMTP_Clear_Errorstack(g_dev);
    uint32_t id = LIBMTP_Create_Folder(g_dev, name, p.parent, p.storage);
    free(name);
    cache_drop(p.storage, p.parent);
    if (id == 0) { fail("io", "Could not create the folder."); return; }
    ok();
}

static int progress_cb(uint64_t sent, uint64_t total, void const *const data)
{
    (void) total;
    (void) data;
    char b[24];
    snprintf(b, sizeof b, "%llu", (unsigned long long) sent);
    reply("p", 1, b);
    return g_cancel ? 1 : 0;
}

/* Sends a local file into folder (storage, parent) under `name`. Returns the new id or 0. */
static uint32_t send_file(int fd, uint64_t size, time_t mtime, uint32_t storage, uint32_t parent,
                          const char *name, int with_progress)
{
    LIBMTP_file_t *f = LIBMTP_new_file_t();
    f->filename = strdup(name);
    f->filesize = size;
    f->filetype = LIBMTP_FILETYPE_UNKNOWN;
    f->parent_id = parent == ROOT ? 0 : parent;
    f->storage_id = storage;
    f->modificationdate = mtime;
    int r = LIBMTP_Send_File_From_File_Descriptor(g_dev, fd, f, with_progress ? progress_cb : NULL, NULL);
    uint32_t id = r == 0 ? f->item_id : 0;
    LIBMTP_destroy_file_t(f);
    return id;
}

static void do_touch(const char *path)
{
    place_t p;
    const char *code;
    if (resolve(path, &p, 1, GUARD, &code)) { fail(code, path); return; }
    if (p.exists) { err("exist", path); return; }
    if (p.parent == ROOT && p.storage_index < 0) { err("inval", path); return; }
    if (taken_in_other_case(&p, 0)) return;
    int fd = open("/dev/null", O_RDONLY);
    uint32_t id = send_file(fd, 0, time(NULL), p.storage, p.parent, p.name, 0);
    close(fd);
    cache_drop(p.storage, p.parent);
    if (!id) { fail("io", "Could not create the file."); return; }
    ok();
}

static int remove_object(uint32_t storage, uint32_t handle, int folder)
{
    LIBMTP_Clear_Errorstack(g_dev);
    if (LIBMTP_Delete_Object(g_dev, handle) == 0) return 0;
    LIBMTP_Clear_Errorstack(g_dev);
    if (!folder) return -1;
    /* Some phones refuse to delete a folder that is not empty: empty it first. */
    folder_t *f = children(storage, handle, 1);
    if (!f) return -1;
    int n = f->n;
    uint32_t *h = malloc(sizeof *h * (size_t) (n ? n : 1));
    int *d = malloc(sizeof *d * (size_t) (n ? n : 1));
    for (int i = 0; i < n; i++) { h[i] = f->e[i].handle; d[i] = f->e[i].is_folder; }
    cache_drop(storage, handle);
    int r = 0;
    for (int i = 0; i < n && r == 0; i++) r = remove_object(storage, h[i], d[i]);
    free(h);
    free(d);
    if (r) return r;
    return LIBMTP_Delete_Object(g_dev, handle) == 0 ? 0 : -1;
}

static void do_rm(const char *path)
{
    place_t p;
    const char *code;
    if (resolve(path, &p, 0, CACHED, &code)) { fail(code, path); return; }
    if (p.handle == ROOT || p.storage_index < 0) { err("inval", "A storage cannot be deleted."); return; }
    int r = remove_object(p.storage, p.handle, p.folder);
    cache_drop(p.storage, p.parent);
    if (p.folder) cache_drop(p.storage, p.handle);
    if (r) { fail("io", "Could not delete it."); return; }
    ok();
}

/* Whether the phone counts anything in a folder, asked of the phone now: 0 nothing, 1 something, -1 it
 * does not say. The count, not children(): a list leaves out objects that the phone says nothing about.
 * The answer is read here, because ptp_getobjecthandles() makes 0 objects of a missing or cut off one:
 * only the number 0 and nothing after it means an empty folder. */
static int anything_in(uint32_t storage, uint32_t handle)
{
    PTPContainer ask = { .Code = PTP_OC_GetObjectHandles, .Param1 = storage, .Param2 = 0, .Param3 = handle, .Nparam = 3 };
    unsigned char *data = NULL;
    unsigned int len = 0;
    uint16_t rc = ptp_transaction((PTPParams *) g_dev->params, &ask, PTP_DP_GETDATA, 0, &data, &len);
    int r = -1;
    if (rc == PTP_RC_OK && data && len >= 4) {
        int none = !data[0] && !data[1] && !data[2] && !data[3];
        r = !none ? 1 : len == 4 ? 0 : -1;
    }
    free(data);
    return r;
}

/* Removes a folder that has nothing in it (#120). Android (AOSP) does not refuse to delete a full folder, it
 * deletes everything in it (deletePath in MtpUtils.cpp); other makers may do either. So the count right before the delete is the only
 * guard. Never remove_object(), which empties a folder that the phone would not delete. */
static void do_rmdir(const char *path)
{
    place_t p;
    const char *code;
    if (resolve(path, &p, 0, GUARD, &code)) { fail(code, path); return; }
    if (p.handle == ROOT || p.storage_index < 0) { err("inval", "A storage cannot be deleted."); return; }
    if (!p.folder) { err("notdir", path); return; }
    cache_drop(p.storage, p.handle);
    int full = anything_in(p.storage, p.handle);
    if (full < 0) { fail("io", "Could not read the folder."); return; }
    if (full) { err("notempty", path); return; }
    LIBMTP_Clear_Errorstack(g_dev);
    int r = LIBMTP_Delete_Object(g_dev, p.handle);
    cache_drop(p.storage, p.parent);
    if (r == 0) { ok(); return; }
    LIBMTP_Clear_Errorstack(g_dev);
    /* A phone that does refuse: something came into the folder after the count. */
    if (anything_in(p.storage, p.handle) > 0) { err("notempty", path); return; }
    fail("io", "Could not delete it.");
}

static int same_but_case(const char *a, const char *b)
{
    CFStringRef x = CFStringCreateWithCString(NULL, a, kCFStringEncodingUTF8);
    CFStringRef y = CFStringCreateWithCString(NULL, b, kCFStringEncodingUTF8);
    int same = x && y ? CFStringCompare(x, y, kCFCompareCaseInsensitive | kCFCompareNonliteral) == kCFCompareEqualTo
                      : strcasecmp(a, b) == 0;
    if (x) CFRelease(x);
    if (y) CFRelease(y);
    return same;
}

/* libmtp remembers what it read about an object and gives that for the folders it lists one object at
 * a time (the top of a storage): after a rename the old name would stay, and the next request would
 * take the wrong object for it. So every change of a name or a place goes through these two. */
static int set_name(uint32_t handle, const char *name)
{
    LIBMTP_Clear_Errorstack(g_dev);
    int r = LIBMTP_Set_Object_String(g_dev, handle, LIBMTP_PROPERTY_ObjectFileName, name);
    ptp_remove_object_from_cache((PTPParams *) g_dev->params, handle);
    return r;
}

static int set_place(uint32_t handle, uint32_t storage, uint32_t parent)
{
    LIBMTP_Clear_Errorstack(g_dev);
    int r = LIBMTP_Move_Object(g_dev, handle, storage, parent == ROOT ? 0 : parent);
    ptp_remove_object_from_cache((PTPParams *) g_dev->params, handle);
    return r;
}

/* An object on its way through a mv: where it is and what it is called now. */
typedef struct {
    uint32_t handle, storage, parent;
    char name[600];
} item_t;

/* Renames it (to a name nothing in the folder has) and looks whether it has the name: the phone's
 * answer alone is not enough to go on with the next step. The phone may give it a new number. */
static int give_name(item_t *it, const char *name)
{
    int r = set_name(it->handle, name);
    folder_t *f = children(it->storage, it->parent, 1);
    smtpfs_entry_t *e = f ? find(f, name) : NULL;
    int done = e && (r == 0 || e->handle == it->handle);
    if (done) it->handle = e->handle;
    if (done || (!f && r == 0)) snprintf(it->name, sizeof it->name, "%s", name);
    return done ? 0 : -1;
}

/* The same for a move into another folder, where nothing has its name. */
static int give_place(item_t *it, uint32_t storage, uint32_t parent)
{
    int r = set_place(it->handle, storage, parent);
    cache_drop(it->storage, it->parent);
    folder_t *f = children(storage, parent, 1);
    smtpfs_entry_t *e = f ? find(f, it->name) : NULL;
    uint32_t now = e ? e->handle : 0;
    int done = e && (r == 0 || now == it->handle);
    if (e && !done) {
        /* Refused, yet the name is there: moved under a new handle if the old folder has lost it. */
        folder_t *from = children(it->storage, it->parent, 1);
        done = from != NULL;
        for (int i = 0; from && i < from->n; i++)
            if (from->e[i].handle == it->handle) done = 0;
    }
    if (done) it->handle = now;
    if (done || (!f && r == 0)) { it->storage = storage; it->parent = parent; }
    return done ? 0 : -1;
}

/* A name that is free in both folders and from which a person can still tell what the item was:
 * "photo.bamboo-rename-0.jpg". -1 when a folder cannot be read. */
static int name_between(const place_t *a, const place_t *b, char *out, size_t size)
{
    const char *dot = a->folder ? NULL : strrchr(a->name, '.');
    if (!dot || dot == a->name || strlen(dot) >= 16) dot = "";
    size_t stem = strlen(a->name) - strlen(dot);
    if (stem > 200) {   /* a name may have 255 bytes; never cut a letter in half */
        stem = 200;
        while (stem && ((unsigned char) a->name[stem] & 0xC0) == 0x80) stem--;
    }
    for (unsigned n = 0;; n++) {
        snprintf(out, size, "%.*s.bamboo-rename-%u%s", (int) stem, a->name, n, dot);
        folder_t *f = children(a->storage, a->parent, 0);
        if (!f) return -1;
        if (find_other_case(f, out, 0)) continue;
        f = children(b->storage, b->parent, 0);
        if (!f) return -1;
        if (!find_other_case(f, out, 0)) return 0;
    }
}

/* It broke off in the middle: says under which name the item is, also when the phone is gone. */
static void left_as(const char *name)
{
    LIBMTP_Clear_Errorstack(g_dev);
    if (LIBMTP_Get_Storage(g_dev, LIBMTP_STORAGE_SORTBY_NOTSORTED) < 0) {
        reply("err", 3, "gone", "The phone is no longer connected.", name);
        exit(3);
    }
    LIBMTP_Clear_Errorstack(g_dev);
    err("left", name);
}

static void do_mv(const char *from, const char *to)
{
    place_t a, b;
    const char *code;
    if (resolve(from, &a, 0, CACHED, &code)) { fail(code, from); return; }
    if (a.handle == ROOT || a.storage_index < 0) { err("inval", "A storage cannot be renamed."); return; }
    if (resolve(to, &b, 1, GUARD, &code)) { fail(code, to); return; }
    if (b.exists) { err("exist", to); return; }
    if (b.storage_index < 0) { err("inval", to); return; }
    if (taken_in_other_case(&b, a.handle)) return;

    int moving = b.parent != a.parent || b.storage != a.storage;
    int renaming = strcmp(a.name, b.name) != 0;
    item_t it = { .handle = a.handle, .storage = a.storage, .parent = a.parent };
    snprintf(it.name, sizeof it.name, "%s", a.name);

    if (!moving) {
        if (!renaming) { ok(); return; }
        if (!same_but_case(a.name, b.name)) {
            int r = set_name(a.handle, b.name);
            cache_drop(a.storage, a.parent);
            if (r) fail("io", "Could not rename it."); else ok();
            return;
        }
        /* Android answers a rename that changes only the case of a name with OK, but keeps a second,
         * empty entry beside the item, and deleting that entry deletes the item (seen on a Samsung,
         * 2026-12-25). Through a name of its own in between there is no second entry. */
    } else if (!renaming) {
        if (give_place(&it, b.storage, b.parent) == 0) { ok(); return; }
        if (it.parent == b.parent && it.storage == b.storage) { left_as(it.name); return; }
        fail("nomove", "The phone does not move it.");
        return;
    }

    /* A new folder and a new name: the phone refuses a move into a folder that has the old name (#9),
     * so the item goes there under a name that neither folder has. */
    char between[300];
    if (name_between(&a, &b, between, sizeof between)) { fail("io", "Could not read the folder."); return; }
    int moved = 1;
    if (give_name(&it, between) == 0
        && (!moving || (moved = give_place(&it, b.storage, b.parent) == 0))
        && give_name(&it, b.name) == 0) { ok(); return; }

    /* Back to where it was. */
    int back = it.parent == a.parent && it.storage == a.storage;
    if (!back) back = give_place(&it, a.storage, a.parent) == 0;
    if (back && strcmp(it.name, a.name) != 0) back = give_name(&it, a.name) == 0;
    if (!back) { left_as(it.name); return; }
    if (!moved) { fail("nomove", "The phone does not move it."); return; }
    fail("io", moving ? "Could not move it." : "Could not rename it.");
}

static void do_get(const char *path, const char *local)
{
    place_t p;
    const char *code;
    if (resolve(path, &p, 0, CACHED, &code)) { fail(code, path); return; }
    if (p.folder) { err("isdir", path); return; }
    g_cancel = 0;
    if (p.size == 0) {
        /* Listed while the phone was still making it, perhaps: ask again before taking it for an
         * empty file, or a move would delete what has been written since (#6). libmtp remembers the
         * size too, and would give the old one without asking the phone. */
        ptp_remove_object_from_cache((PTPParams *) g_dev->params, p.handle);
        if (!children(p.storage, p.parent, 1)) { fail("io", "Could not read the folder."); return; }
        if (resolve(path, &p, 0, CACHED, &code)) { fail(code, path); return; }
        if (p.folder) { err("isdir", path); return; }
    }
    if (p.size == 0) {
        int fd = open(local, O_WRONLY | O_CREAT | O_TRUNC, 0600);
        if (fd < 0) { err("io", strerror(errno)); return; }
        close(fd);
        ok();
        return;
    }
    LIBMTP_Clear_Errorstack(g_dev);
    int r = LIBMTP_Get_File_To_File(g_dev, p.handle, local, progress_cb, NULL);
    if (r != 0) {
        unlink(local);
        if (g_cancel) { LIBMTP_Clear_Errorstack(g_dev); err("cancel", "Cancelled."); return; }
        fail("io", "Could not read the file from the phone.");
        return;
    }
    ok();
}

#define THUMB_MAX_BYTES (4u * 1024 * 1024)

static void do_thumb(const char *path, const char *local)
{
    place_t p;
    const char *code;
    if (resolve(path, &p, 0, CACHED, &code)) { fail(code, path); return; }
    if (p.folder) { err("isdir", path); return; }
    LIBMTP_Clear_Errorstack(g_dev);
    unsigned char *data = NULL;
    unsigned int size = 0;
    uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    /* ptp_getthumb, not LIBMTP_Get_Thumbnail: that one drops the response code. */
    uint16_t rc = ptp_getthumb((PTPParams *) g_dev->params, p.handle, &data, &size);
    uint64_t ms = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1000000;
    if (rc == PTP_RC_OK && (!data || size == 0)) rc = PTP_RC_NoThumbnailPresent;
    /* A thumbnail is a few KB; a phone that sends more is treated as having none (MTPThumbnail.maxBytes). */
    if (rc == PTP_RC_OK && size > THUMB_MAX_BYTES) rc = PTP_RC_NoThumbnailPresent;
    if (rc != PTP_RC_OK) {
        free(data);
        LIBMTP_Clear_Errorstack(g_dev);
        /* "nothumb" only when the phone says it has none: Android answers GeneralError for a
         * picture without one and for a video. Anything else (busy, timeout, USB) is "io", which
         * may pass. GeneralError can in rare cases be temporary too, so the caller keeps nothumb
         * for this connection only. */
        if (rc == PTP_RC_NoThumbnailPresent || rc == PTP_RC_GeneralError) {
            err("nothumb", "The phone has no thumbnail for this file.");
        } else if (rc == PTP_RC_InvalidObjectHandle) {
            err("noent", path);
        } else {
            fail("io", "The phone did not send the thumbnail.");
        }
        return;
    }
    int fd = open(local, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    int e = errno;
    int bad = fd < 0;
    for (unsigned int done = 0; !bad && done < size;) {
        ssize_t n = write(fd, data + done, size - done);
        if (n < 0 && errno == EINTR) continue;   /* SIGUSR1 is the cancel signal */
        if (n <= 0) { e = n < 0 ? errno : EIO; bad = 1; } else done += (unsigned int) n;
    }
    if (fd >= 0) close(fd);
    free(data);
    if (bad) {
        /* When open failed there is nothing of ours to remove; a file there is not ours. */
        if (fd >= 0) unlink(local);
        err("io", strerror(e));
        return;
    }
    char b[24], m[24];
    snprintf(b, sizeof b, "%u", size);
    snprintf(m, sizeof m, "%llu", (unsigned long long) ms);
    reply("t", 2, b, m);
    ok();
}

/* BAM-101: a part of a file, for the decoder to read a video without the whole of it. */
static void do_range(const char *path, const char *offset_text, const char *length_text, const char *local)
{
    place_t p;
    const char *code;
    char *end = NULL;
    errno = 0;
    unsigned long long off = strtoull(offset_text, &end, 10);
    if (errno || !*offset_text || *end) { err("inval", "Bad offset."); return; }
    unsigned long long want = strtoull(length_text, &end, 10);
    if (errno || !*length_text || *end) { err("inval", "Bad length."); return; }
    if (resolve(path, &p, 0, CACHED, &code)) { fail(code, path); return; }
    if (p.folder) { err("isdir", path); return; }
    uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    unsigned char *data = NULL;
    unsigned int size = 0;
    /* Never at or past the end (the phone may hang), never more than MAX_RANGE. */
    if (off < p.size && want > 0) {
        uint64_t n = want;
        if (n > MAX_RANGE) n = MAX_RANGE;
        if (n > p.size - off) n = p.size - off;
        PTPParams *params = (PTPParams *) g_dev->params;
        int has64 = ptp_operation_issupported(params, PTP_OC_ANDROID_GetPartialObject64);
        if (!has64 && !ptp_operation_issupported(params, PTP_OC_GetPartialObject)) {
            err("nopartial", "The phone cannot send parts of a file.");
            return;
        }
        if (!has64 && (off >> 32) != 0) {
            err("nooffset64", "The phone cannot read past 4 GiB.");
            return;
        }
        LIBMTP_Clear_Errorstack(g_dev);
        if (LIBMTP_GetPartialObject(g_dev, p.handle, off, (uint32_t) n, &data, &size) != 0) {
            free(data);
            LIBMTP_Clear_Errorstack(g_dev);
            fail("io", "The phone did not send the part of the file.");
            return;
        }
        if (size > n) size = (unsigned int) n;   /* never trust the phone with more than asked */
    }
    uint64_t ms = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1000000;
    int fd = open(local, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    int e = errno;
    int bad = fd < 0;
    for (unsigned int done = 0; !bad && done < size;) {
        ssize_t n = write(fd, data + done, size - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { e = n < 0 ? errno : EIO; bad = 1; } else done += (unsigned int) n;
    }
    if (fd >= 0) close(fd);
    free(data);
    if (bad) {
        if (fd >= 0) unlink(local);
        err("io", strerror(e));
        return;
    }
    char b[24], m[24];
    snprintf(b, sizeof b, "%u", size);
    snprintf(m, sizeof m, "%llu", (unsigned long long) ms);
    reply("t", 2, b, m);
    ok();
}

static void do_put(const char *local, const char *path)
{
    place_t p;
    const char *code;
    if (resolve(path, &p, 1, GUARD, &code)) { fail(code, path); return; }
    if (p.exists && p.folder) { err("isdir", path); return; }
    if (p.storage_index < 0 || (p.parent == ROOT && p.handle == ROOT)) { err("inval", path); return; }
    if (!p.exists && taken_in_other_case(&p, 0)) return;
    int fd = open(local, O_RDONLY);
    if (fd < 0) { err("io", strerror(errno)); return; }
    struct stat st;
    fstat(fd, &st);
    uint64_t asked = now_ms();

    char tmp[600];
    snprintf(tmp, sizeof tmp, ".%s.bamboo-%08x", p.name, arc4random());
    g_cancel = 0;
    LIBMTP_Clear_Errorstack(g_dev);
    uint32_t id = send_file(fd, (uint64_t) st.st_size, st.st_mtime, p.storage, p.parent, tmp, 1);
    close(fd);
    cache_drop(p.storage, p.parent);
    if (!id) {
        if (g_cancel) {
            LIBMTP_Clear_Errorstack(g_dev);
            smtpfs_settle_after_cancel(g_dev);
            /* A cancelled send can leave a partial object under the temporary name. */
            place_t t;
            char tpath[4700];
            snprintf(tpath, sizeof tpath, "%s", path);
            char *slash = strrchr(tpath, '/');
            if (slash) {
                snprintf(slash + 1, sizeof tpath - (size_t) (slash + 1 - tpath), "%s", tmp);
                const char *c2;
                if (resolve(tpath, &t, 0, CACHED, &c2) == 0) LIBMTP_Delete_Object(g_dev, t.handle);
                LIBMTP_Clear_Errorstack(g_dev);
            }
            cache_drop(p.storage, p.parent);
            err("cancel", "Cancelled.");
            return;
        }
        fail("io", "Could not send the file to the phone.");
        return;
    }
    if (aged(asked)) {
        /* A long send: what was found before it may no longer hold. */
        place_t q;
        if (p.exists) ptp_remove_object_from_cache((PTPParams *) g_dev->params, p.handle);
        int lost = resolve(path, &q, 1, GUARD, &code);
        int same = !lost && q.exists == p.exists && (!q.exists || (q.handle == p.handle && q.size == p.size && q.mtime == p.mtime));
        folder_t *f = same && !q.exists ? children(q.storage, q.parent, GUARD) : NULL;
        if (!same || (f && find_other_case(f, p.name, id))) {
            LIBMTP_Delete_Object(g_dev, id);
            LIBMTP_Clear_Errorstack(g_dev);
            cache_drop(p.storage, p.parent);
            if (lost) fail(code, path); else err(p.exists ? "changed" : "exist", path);
            return;
        }
    }
    if (p.exists && LIBMTP_Delete_Object(g_dev, p.handle) != 0) {
        LIBMTP_Delete_Object(g_dev, id);
        LIBMTP_Clear_Errorstack(g_dev);
        fail("io", "Could not replace the old file.");
        return;
    }
    if (set_name(id, p.name) != 0) {
        LIBMTP_Clear_Errorstack(g_dev);
        char msg[800];
        snprintf(msg, sizeof msg, "The file is on the phone, but under the name %s.", tmp);
        err("io", msg);
        return;
    }
    cache_drop(p.storage, p.parent);
    ok();
}

/* ---------- start ------------------------------------------------------------------- */

static void on_usr1(int sig) { (void) sig; g_cancel = 1; }

int main(int argc, char **argv)
{
    int bus = -1, address = -1, list = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--bus") && i + 1 < argc) bus = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--address") && i + 1 < argc) address = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--list")) list = 1;
        else { fprintf(stderr, "usage: mtp-session [--list] [--bus N --address M]\n"); return 2; }
    }
    signal(SIGPIPE, SIG_IGN);
    struct sigaction sa = { 0 };
    sa.sa_handler = on_usr1;
    sigaction(SIGUSR1, &sa, NULL);
    int channel = dup(STDOUT_FILENO);
    dup2(STDERR_FILENO, STDOUT_FILENO);
    g_out = fdopen(channel, "w");
    setvbuf(g_out, NULL, _IOLBF, 0);

    LIBMTP_Init();
    LIBMTP_raw_device_t *raw = NULL;
    int nraw = 0;
    LIBMTP_error_number_t e = LIBMTP_Detect_Raw_Devices(&raw, &nraw);
    if (list) {
        if (e == LIBMTP_ERROR_NONE)
            for (int i = 0; i < nraw; i++)
                fprintf(g_out, "d\t%u\t%u\t%04x\t%04x\n", raw[i].bus_location, raw[i].devnum,
                       raw[i].device_entry.vendor_id, raw[i].device_entry.product_id);
        free(raw);
        return 0;
    }
    if (e != LIBMTP_ERROR_NONE || nraw == 0) {
        err("nodevice", "No phone in File transfer mode was found.");
        return 1;
    }
    int pick = bus < 0 ? 0 : -1;
    for (int i = 0; i < nraw && pick < 0; i++)
        if ((int) raw[i].bus_location == bus && (int) raw[i].devnum == address) pick = i;
    if (pick < 0) {
        free(raw);
        err("nodevice", "The phone was not found on USB.");
        return 1;
    }
    g_dev = LIBMTP_Open_Raw_Device_Uncached(&raw[pick]);
    free(raw);
    if (!g_dev) {
        err("busy", "The phone could not be opened. Another app may be using it.");
        return 1;
    }
    char *model = LIBMTP_Get_Modelname(g_dev);
    char *serial = LIBMTP_Get_Serialnumber(g_dev);
    load_storages();
    reply("ready", 2, model ? model : "", serial ? serial : "");
    free(model);
    free(serial);

    char *line = NULL;
    size_t cap = 0;
    ssize_t len;
    while ((len = getline(&line, &cap, stdin)) > 0) {
        if (line[len - 1] == '\n') line[--len] = 0;
        if (len && line[len - 1] == '\r') line[--len] = 0;
        char *f[5];
        int n = split(line, f, 5);
        const char *op = f[0];
        if (!strcmp(op, "quit")) break;
        else if (!strcmp(op, "storages")) do_storages();
        else if (!strcmp(op, "list") && n >= 2) do_list(f[1]);
        else if (!strcmp(op, "stat") && n >= 2) do_stat(f[1]);
        else if (!strcmp(op, "mkdir") && n >= 2) do_mkdir(f[1]);
        else if (!strcmp(op, "touch") && n >= 2) do_touch(f[1]);
        else if (!strcmp(op, "rm") && n >= 2) do_rm(f[1]);
        else if (!strcmp(op, "rmdir") && n >= 2) do_rmdir(f[1]);
        else if (!strcmp(op, "mv") && n >= 3) do_mv(f[1], f[2]);
        else if (!strcmp(op, "get") && n >= 3) do_get(f[1], f[2]);
        else if (!strcmp(op, "thumb") && n >= 3) do_thumb(f[1], f[2]);
        else if (!strcmp(op, "range") && n >= 5) do_range(f[1], f[2], f[3], f[4]);
        else if (!strcmp(op, "put") && n >= 3) do_put(f[1], f[2]);
        else err("inval", "Unknown request.");
    }
    free(line);
    cache_clear();
    LIBMTP_Release_Device(g_dev);
    return 0;
}
