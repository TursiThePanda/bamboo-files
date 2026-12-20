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
- Helper and test programs report errors with a message and `exit(1)`. No `fatalError`,
  `precondition`, `assert` or `try!`/`as!` as an error path: a trap opens a crash report on David's Mac.
