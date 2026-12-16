# Notes for agents

- Do not run scripts whose header says they need a normal login session
  (`archiver-tests.sh`, `decoder-*.sh`) from the waker's sandbox. They build and launch apps that
  crash with a "quit unexpectedly" dialog on David's screen. The scripts now detect the sandbox and
  exit 77 without building anything; do not work around that.
- Helper and test programs report errors with a message and `exit(1)`. No `fatalError`,
  `precondition`, `assert` or `try!`/`as!` as an error path: a trap opens a crash report on David's Mac.
