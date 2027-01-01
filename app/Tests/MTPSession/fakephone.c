/* A phone in memory instead of libmtp, for app/MTPHelper/mtp-session.c. Its storage is like
 * Android's: names that differ only in case are one name, and a rename onto a taken name replaces
 * what was there without a word. Like a Samsung, it keeps a second, empty entry after a rename that
 * changes only the case. FAKEPHONE_NORENAME=<name>: a rename to that name fails.
 * FAKEPHONE_GROW=<name>: that file is listed with 0 bytes the first time, like a picture that the phone
 * is still writing. Like libmtp, it keeps saying so until the object is taken out of its cache; the
 * name is remembered the same way. A move into a folder that has the name is refused, and so is a new
 * folder with the parent 0 (the top of the storage is 0xFFFFFFFF, but 0 for a move and in libmtp's send).
 * FAKEPHONE_NOMOVE=1: every move is refused. FAKEPHONE_DROP=<name>: the cable is pulled when an object
 * is to get that name. FAKEPHONE_PERSON=<name>: the person changes that file in DCIM on the phone, or makes it,
 * when the storages are asked for once more ("storages"); FAKEPHONE_MEANWHILE=<name>: while a file is sent.
 * A delete of a folder takes everything in it along without a word, as Android does (deletePath in MtpUtils.cpp);
 * FAKEPHONE_REFUSEFULL=1: this phone refuses a full one. FAKEPHONE_LATE=<name>: an app on the phone saves that file
 * into DCIM/Sub right after the folder was listed. FAKEPHONE_UNREADABLE=<name>: the phone counts that object but
 * says nothing about it, and libmtp then leaves it out of the list without an error. FAKEPHONE_NOHANDLES=1: it
 * does not say what is in a folder; =empty: it says OK and sends nothing; =cut: the numbers break off. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <libmtp.h>
#include "ptp.h"
#include "mtp-batch.h"

#define TOP 0u
typedef struct { uint32_t id, parent; int folder, used, listed; char name[256]; char seen[256]; char data[256]; uint64_t size, seensize; } obj_t;
static obj_t o[64];
static uint32_t next_id = 10;
static int gone;
static LIBMTP_devicestorage_t storage = { .id = 1, .StorageDescription = "Internal", .FreeSpaceInBytes = 1 << 30, .MaxCapacity = 1 << 30 };
static LIBMTP_mtpdevice_t device;

static obj_t *get(uint32_t id) { for (int i = 0; i < 64; i++) if (o[i].used && o[i].id == id) return &o[i]; return NULL; }
static obj_t *add(uint32_t parent, const char *name, int folder, const char *data)
{
    for (int i = 0; i < 64; i++) if (!o[i].used) {
        o[i] = (obj_t) { .id = next_id++, .parent = parent, .folder = folder, .used = 1 };
        snprintf(o[i].name, sizeof o[i].name, "%s", name);
        snprintf(o[i].data, sizeof o[i].data, "%s", data);
        o[i].size = strlen(data);
        return &o[i];
    }
    abort();
}

static void person_in(uint32_t dcim, const char *name)
{
    if (!name) return;
    for (int i = 0; i < 64; i++) if (o[i].used && o[i].parent == dcim && !strcasecmp(o[i].name, name)) {
        snprintf(o[i].data, sizeof o[i].data, "%s", "made by the person");
        o[i].size = strlen(o[i].data);
        return;
    }
    add(dcim, name, 0, "made by the person");
}
static void person(const char *name) { person_in(o[0].id, name); }
static uint32_t sub(void) { for (int i = 0; i < 64; i++) if (o[i].used && !strcmp(o[i].name, "Sub")) return o[i].id; return 0; }

void LIBMTP_Init(void)
{
    uint32_t dcim = add(TOP, "DCIM", 1, "")->id;
    add(dcim, "foto.jpg", 0, "old picture");
    add(dcim, "empty.txt", 0, "");
    add(dcim, "new.jpg", 0, "whole picture");
    add(dcim, "Sub", 1, "");
    add(dcim, "Caf\xC3\xA9.txt", 0, "coffee");
}
LIBMTP_error_number_t LIBMTP_Detect_Raw_Devices(LIBMTP_raw_device_t **d, int *n) { *d = calloc(1, sizeof **d); *n = 1; return LIBMTP_ERROR_NONE; }
LIBMTP_mtpdevice_t *LIBMTP_Open_Raw_Device_Uncached(LIBMTP_raw_device_t *d) { (void) d; device.storage = &storage; return &device; }
void LIBMTP_Release_Device(LIBMTP_mtpdevice_t *d) { (void) d; }
char *LIBMTP_Get_Modelname(LIBMTP_mtpdevice_t *d) { (void) d; return strdup("Fake"); }
char *LIBMTP_Get_Serialnumber(LIBMTP_mtpdevice_t *d) { (void) d; return strdup("1"); }
int LIBMTP_Get_Storage(LIBMTP_mtpdevice_t *d, int s) { (void) d; (void) s; static int asked; if (asked++) person(getenv("FAKEPHONE_PERSON")); return gone ? -1 : 0; }
void LIBMTP_Clear_Errorstack(LIBMTP_mtpdevice_t *d) { (void) d; }
LIBMTP_error_t *LIBMTP_Get_Errorstack(LIBMTP_mtpdevice_t *d) { (void) d; static LIBMTP_error_t e; return gone ? &e : NULL; }
LIBMTP_file_t *LIBMTP_new_file_t(void) { return calloc(1, sizeof(LIBMTP_file_t)); }
void LIBMTP_destroy_file_t(LIBMTP_file_t *f) { free(f->filename); free(f); }

LIBMTP_file_t *LIBMTP_Get_Files_And_Folders(LIBMTP_mtpdevice_t *d, uint32_t const s, uint32_t const parent)
{
    (void) d; (void) s;
    const char *grow = getenv("FAKEPHONE_GROW");
    LIBMTP_file_t *list = NULL;
    if (gone) return NULL;
    for (int i = 0; i < 64; i++) if (o[i].used && o[i].parent == (parent == LIBMTP_FILES_AND_FOLDERS_ROOT ? TOP : parent)) {
        const char *mute = getenv("FAKEPHONE_UNREADABLE");
        if (mute && !strcmp(mute, o[i].name)) continue;
        LIBMTP_file_t *f = LIBMTP_new_file_t();
        f->item_id = o[i].id;
        if (!*o[i].seen) { snprintf(o[i].seen, sizeof o[i].seen, "%s", o[i].name); o[i].seensize = o[i].size; }
        f->filename = strdup(o[i].seen);
        f->filesize = grow && !strcmp(grow, o[i].name) && !o[i].listed ? 0 : o[i].seensize;
        f->filetype = o[i].folder ? LIBMTP_FILETYPE_FOLDER : LIBMTP_FILETYPE_UNKNOWN;
        f->next = list;
        list = f;
    }
    if (parent == sub()) person_in(parent, getenv("FAKEPHONE_LATE"));
    return list;
}
int smtpfs_list_children_batched(LIBMTP_mtpdevice_t *d, uint32_t s, uint32_t p, smtpfs_entry_t **e, int *n) { (void) d; (void) s; (void) p; (void) e; (void) n; return -1; }
void smtpfs_settle_after_cancel(LIBMTP_mtpdevice_t *d) { (void) d; }
void smtpfs_free_entries(smtpfs_entry_t *e, int n) { for (int i = 0; i < n; i++) free(e[i].name); free(e); }

uint32_t LIBMTP_Create_Folder(LIBMTP_mtpdevice_t *d, char *name, uint32_t parent, uint32_t s) { (void) d; (void) s; return parent == 0 ? 0 : add(parent == 0xFFFFFFFFu ? TOP : parent, name, 1, "")->id; }
/* GetObjectHandles only: how many, then their numbers, as they come over the cable. */
uint16_t ptp_transaction(PTPParams *p, PTPContainer *ask, uint16_t flags, uint64_t sendlen, unsigned char **data, unsigned int *len)
{
    (void) p; (void) sendlen;
    const char *how = getenv("FAKEPHONE_NOHANDLES");
    *data = NULL;
    *len = 0;
    if (gone || ask->Code != PTP_OC_GetObjectHandles || flags != PTP_DP_GETDATA || (how && !strcmp(how, "1"))) return PTP_RC_GeneralError;
    if (how && !strcmp(how, "empty")) return PTP_RC_OK;
    uint32_t *h = calloc(65, sizeof *h);
    for (int i = 0; i < 64; i++) if (o[i].used && o[i].parent == ask->Param3) { h[0]++; h[h[0]] = o[i].id; }
    *data = (unsigned char *) h;
    *len = how ? 2 : 4 * (h[0] + 1);
    return PTP_RC_OK;
}
int LIBMTP_Delete_Object(LIBMTP_mtpdevice_t *d, uint32_t id)
{
    obj_t *x = get(id);
    if (!x || gone) return -1;
    for (int i = 0; i < 64; i++) if (o[i].used && o[i].parent == id) {
        if (getenv("FAKEPHONE_REFUSEFULL")) return -1;
        LIBMTP_Delete_Object(d, o[i].id);
    }
    x->used = 0;
    return 0;
}
static void replace_at(obj_t *x, uint32_t parent, const char *name)
{
    for (int i = 0; i < 64; i++)
        if (o[i].used && &o[i] != x && o[i].parent == parent && !strcasecmp(o[i].name, name)) o[i].used = 0;
}
int LIBMTP_Set_Object_String(LIBMTP_mtpdevice_t *d, uint32_t const id, LIBMTP_property_t const p, char const *const v)
{
    (void) d; (void) p;
    obj_t *x = get(id);
    if (!x || gone) return -1;
    const char *drop = getenv("FAKEPHONE_DROP");
    if (drop && !strcmp(drop, v)) { gone = 1; return -1; }
    const char *no = getenv("FAKEPHONE_NORENAME");
    if (no && !strcmp(no, v)) return -1;
    replace_at(x, x->parent, v);
    if (strcmp(x->name, v) && !strcasecmp(x->name, v)) { add(x->parent, v, 0, ""); return 0; }
    snprintf(x->name, sizeof x->name, "%s", v);
    return 0;
}
int LIBMTP_Move_Object(LIBMTP_mtpdevice_t *d, uint32_t id, uint32_t s, uint32_t parent)
{
    (void) d; (void) s;
    obj_t *x = get(id);
    if (!x || gone || getenv("FAKEPHONE_NOMOVE")) return -1;
    for (int i = 0; i < 64; i++) if (o[i].used && o[i].parent == parent && !strcasecmp(o[i].name, x->name)) return -1;
    x->parent = parent;
    if (getenv("FAKEPHONE_SLYMOVE")) { x->id += 1000; return -1; }   /* moved, under a new handle, and says it did not */
    return 0;
}
int LIBMTP_Send_File_From_File_Descriptor(LIBMTP_mtpdevice_t *d, int const fd, LIBMTP_file_t *const f, LIBMTP_progressfunc_t const cb, void const *const data)
{
    (void) d; (void) cb; (void) data;
    char buf[256] = { 0 };
    if (f->filesize && read(fd, buf, sizeof buf - 1) < 0) return -1;
    person(getenv("FAKEPHONE_MEANWHILE"));
    f->item_id = add(f->parent_id, f->filename, 0, buf)->id;
    return 0;
}
int LIBMTP_Get_File_To_File(LIBMTP_mtpdevice_t *d, uint32_t const id, char const *const path, LIBMTP_progressfunc_t const cb, void const *const data)
{
    (void) d; (void) cb; (void) data;
    obj_t *x = get(id);
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (!x || fd < 0) return -1;
    ssize_t n = write(fd, x->data, x->size);
    close(fd);
    return n == (ssize_t) x->size ? 0 : -1;
}
int LIBMTP_GetPartialObject(LIBMTP_mtpdevice_t *d, uint32_t const id, uint64_t off, uint32_t n, unsigned char **data, unsigned int *size) { (void) d; (void) id; (void) off; (void) n; (void) data; (void) size; return -1; }
uint16_t ptp_remove_object_from_cache(PTPParams *p, uint32_t h) { (void) p; obj_t *x = get(h); if (x) { x->listed = 1; *x->seen = 0; } return PTP_RC_OK; }
uint16_t ptp_getthumb(PTPParams *p, uint32_t h, unsigned char **data, unsigned int *len) { (void) p; (void) h; (void) data; (void) len; return PTP_RC_NoThumbnailPresent; }
