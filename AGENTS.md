# Notes for agents

- Do not run scripts whose header says they need a normal login session
  (`archiver-tests.sh`, `decoder-*.sh`) from the waker's sandbox. They build and launch apps that
  crash with a "quit unexpectedly" dialog on David's screen. The scripts now detect the sandbox and
  exit 77 without building anything; do not work around that.
- Build every copy of Bamboo you run on David's Mac with `scripts/build.sh --dev` (bundle id
  `cz.red-panda.bamboo.dev`, `build/Bamboo Files Dev.app`). A plain build has the installed app's id
  `cz.red-panda.bamboo`, so it reads and writes David's settings and, with a removed server, his
  Keychain passwords. Never touch `defaults` of `cz.red-panda.bamboo`, his Keychain or the installed
  app, and do not quit a copy of Bamboo that is already running. Never write the bundle id in the
  Swift code: use `AppIdentity` (id from Info.plist; the release id is `app/bundle-id.txt`).
- Known bugs go to GitHub issues (David, 2026-12-18). Work is still tracked only on the hub; an
  issue at <https://github.com/TursiThePanda/bamboo-files/issues> is for users. A bug gets one only
  when all of these hold: it is in a released version and a user can run into it; we can describe
  and reproduce it; it will not be fixed in the very next release, or a workaround exists. Not for
  GitHub: bugs fixed right away, bugs found only in a development build, ideas, internal cleanup,
  and never a security bug before the fix is released. Write the text in English (what happens,
  steps to reproduce, workaround, affected versions), with nothing about David's network, servers
  or machines. David approves the text before anything is published; agents never post to GitHub.
  Note the issue link in the hub task; the release that fixes it closes the issue.
- Helper and test programs report errors with a message and `exit(1)`. No `fatalError`,
  `precondition`, `assert` or `try!`/`as!` as an error path: a trap opens a crash report on David's Mac.
