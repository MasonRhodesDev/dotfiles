ObjC.import("CoreGraphics");
ObjC.import("stdlib");

const SESSION_STATE = 0;
const LEFT_OPTION = 58;
const LEFT_COMMAND = 55;
const SECONDS_BETWEEN_LOOKS = 0.2;
const STILL_DOWN = 75;

function bothDown() {
  return $.CGEventSourceKeyState(SESSION_STATE, LEFT_OPTION) && $.CGEventSourceKeyState(SESSION_STATE, LEFT_COMMAND);
}

function run(argv) {
  const limit = Number(argv[0]);
  for (let waited = 0; bothDown(); waited += SECONDS_BETWEEN_LOOKS) {
    if (waited >= limit) {
      console.log(`${new Date().toISOString()} Hammerspoon not started: macOS still counts left Cmd and left Opt as down after ${limit} seconds. Waiting again. Touch the trackpad or tap both keys.`);
      $.exit(STILL_DOWN);
    }
    delay(SECONDS_BETWEEN_LOOKS);
  }
}
