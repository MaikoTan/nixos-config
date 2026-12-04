/*
 * Transparent Tiles
 * 上游: https://github.com/BucketHeadP65/Transparent-Tiles
 * (C) 2023 BucketHeadp65
 * GNU General Public License v3.0
 *
 * 已移植到 KWin 6 scripting API：上游只支持 KWin 5（clientList /
 * clientActivated / activeClient 等在 KWin 6 中已移除）。
 */

///////////////////////
// configuration
///////////////////////

const config = {
  // 被覆盖窗口达到多少重叠比例才变透明
  overlapThreshold: Number(readConfig("overlapThreshold", 40)),
  ignoreNonnormal: readConfig("ignoreNonnormal", true),
  ignoreShell: readConfig("ignoreSpecial", true),
  ignoreTransient: readConfig("ignoreTransient", true),
  // excluded/included applications
  excludeMode: readConfig("excludeMode", true),
  excludeForeground: readConfig("excludeForeground", false),
  excludedAppsForeground: readConfig("excludedAppsForeground", "").split(",")
    .map((s) => s.toLowerCase().trim()),
  excludeBackground: readConfig("excludeBackground", false),
  excludedAppsBackground: readConfig("excludedAppsBackground", "").split(",")
    .map((s) => s.toLowerCase().trim()),
  includeMode: readConfig("includeMode", false),
  includeForeground: readConfig("includeForeground", false),
  includedAppsForeground: readConfig("includedAppsForeground", "").split(",")
    .map((s) => s.toLowerCase().trim()),
  includeBackground: readConfig("includeBackground", false),
  includedAppsBackground: readConfig("includedAppsBackground", "").split(",")
    .map((s) => s.toLowerCase().trim()),
};

///////////////////////
// initialization
///////////////////////

const debugMode = readConfig("debugMode", false);
const fullDebugMode = readConfig("fullDebugMode", false);
function debug(...args) {
  if (debugMode) console.debug("transparenttiles:", ...args);
}
function fulldebug(...args) {
  if (fullDebugMode) console.debug("transparenttiles:", ...args);
}
debug("initializing");
debug(
  "ignore non-normal:",
  config.ignoreNonnormal,
  "ignore shell:",
  config.ignoreShell,
  "ignore transient:",
  config.ignoreTransient,
);
debug(
  "exclude (fg, bg):",
  config.excludeMode,
  config.excludedAppsForeground,
  config.excludedAppsBackground,
);
debug(
  "include (fg, bg):",
  config.includeMode,
  config.includedAppsForeground,
  config.includedAppsBackground,
);
debug("");

///////////////////////
// bookkeeping
///////////////////////

// keep track of added windows
var added = [];

// keep track of active windows
var active = [];

// remove other occurrences and add window to top of stack of active
function addActive(window) {
  if (!restored.includes(window)) {
    removeActive(window);
    active.unshift(window);
  }
}

// remove window from stack of active
function removeActive(window) {
  active = active.filter((entry) => entry != window);
}

// keep track of transparent windows
var transparent = [];

// keep track of original opacities
var originalOpacities = new Map();

// remove other occurrences and add window to top of stack of transparent
function addtransparent(window) {
  removetransparent(window);
  transparent.unshift(window);
}

// remove window from stack of transparent
function removetransparent(window) {
  transparent = transparent.filter((entry) => entry != window);
}

// keep track of restored windows
var restored = [];

// keep track of removed windows
var removed = false;

///////////////////////
// set up triggers
///////////////////////

// trigger translucency and restore
// when window is initially present, added or activated
workspace.windowList().forEach(onActivated);
workspace.windowAdded.connect(onActivated);
workspace.windowActivated.connect(onActivated);
function onActivated(window) {
  if (!window) return;
  debug("====================");
  debug("activated", caption(window));
  fulldebug(properties(window));
  addActive(window);
  // 不能在这里把窗口移出 transparent 列表：restoreTransparent 只恢复列表里的
  // 窗口，移出后它被设成的 0 透明度就永远恢复不回来，切换过来会整窗消失。
  MakeTransparentOverlapping(window);
  restoreTransparent(window);
}

// add to watchlist on added and trigger transparency and restore
// when window is moved or resized or screen geometry changes
workspace.windowList().forEach(onAdded);
workspace.windowAdded.connect(onAdded);
function onAdded(window) {
  debug("====================");
  debug("added", caption(window));
  fulldebug(properties(window));
  added = [window];
  onAddedOnRegeometrized(window);
}

// trigger transparency and restore when window geometry changes
function onAddedOnRegeometrized(window) {
  [
    window.frameGeometryChanged,
    window.moveResizedChanged,
    window.fullScreenChanged,
    window.maximizedChanged,
    window.outputChanged,
    window.desktopsChanged,
    window.activitiesChanged,
  ]
    .forEach((signal) => signal.connect(onRegeometrized));
}
function onRegeometrized(window) {
  if (!window) return;
  debug("====================");
  debug("regeometrized", caption(window));
  fulldebug(properties(window));
  MakeTransparentOverlapping(window);
  restoreTransparent(window);
}

// trigger transparency and restore for active window when workspace area changes
[
  workspace.currentDesktopChanged,
  workspace.currentActivityChanged,
  workspace.activitiesChanged,
  workspace.screensChanged,
  workspace.virtualScreenSizeChanged,
  workspace.virtualScreenGeometryChanged,
]
  .forEach((signal) => signal.connect(onRelayouted));
function onRelayouted() {
  debug("====================");
  debug("relayouted");
  onRegeometrized(workspace.activeWindow);
}

// trigger transparency, restore and reactivate
// when window is closed
workspace.windowRemoved.connect(onRemoved);
function onRemoved(window) {
  debug("====================");
  debug("closed", caption(window));
  fulldebug(properties(window));
  removeActive(window);
  removetransparent(window);
  restoreTransparent(window);
  // 窗口销毁后清掉记录，避免脚本常驻时 Map 持续累积
  originalOpacities.delete(window);
  // reactivateRecent();
  removed = true;
}

///////////////////////
// transparency, restore and reactivate
///////////////////////

// Make transparent all windows overlapped by active window
function MakeTransparentOverlapping(active) {
  if (!active) active = workspace.activeWindow;
  debug("make transparent overlapping", active.caption);
  if (!active || ignoreWindow(active) || ignoreFront(active)) return;
  fulldebug(properties(active));

  // only proceed if the window is focused
  if (active && active.active) {
    let others = workspace.windowList();
    for (let i = 0; i < others.length; i++) {
      let other = others[i];
      if (!other || ignoreWindow(other) || ignoreBack(other)) continue;
      if (ignoreOverlap(active, other)) continue;
      fulldebug(properties(other));
      if (overlap(active, other)) {
        debug("  making transparent", caption(other));
        addtransparent(other);
        makeTransparent(other);
      }
    }
  }
}

// restore all previously transparent windows that are now no longer overlapping
function restoreTransparent(active) {
  debug("- apply restore for", caption(active));
  fulldebug(properties(active));

  // if there's an active and focused window, do not restore
  // if (active && active.active) {
  //     debug("not restoring due to active window");
  //     return;
  // }

  // iterate automatically transparent windows (most recent first)
  for (let i = 0; i < transparent.length; i++) {
    let inactive = transparent[i];
    if (!inactive || ignoreWindow(inactive)) continue;
    debug("  - check restore", caption(inactive));
    fulldebug(properties(inactive));

    // check for overlap with other windows
    let noOverlap = true;
    let others = workspace.windowList();
    for (let j = 0; j < others.length; j++) {
      let other = others[j];
      if (!other || ignoreWindow(other)) continue;
      debug("    - check prevent restore for", caption(other));
      fulldebug(properties(other));
      if (
        ((!other.minimized) || restored.includes(other)) &&
        [[inactive, other], [other, inactive]].some(([win1, win2]) =>
          !ignoreFront(win1) && !ignoreBack(win2) &&
          !ignoreOverlap(win1, win2) &&
          overlap(win1, win2) &&
          other.active
        )
      ) {
        debug("    not restoring for", caption(other));
        noOverlap = false;
        break;
      }
    }

    if (noOverlap) {
      debug("    restoring", caption(inactive));
      restored.push(inactive);
    }
  }

  for (let i = 0; i < restored.length; i++) {
    let inactive = restored[i];
    removetransparent(inactive);
    undoTransparency(inactive);
  }
  restored = [];
}

function makeTransparent(window) {
  if (!originalOpacities.has(window)) {
    // 0 可能是上一次脚本实例遗留的（无法得知真实原值），按 1.0 记录，
    // 避免窗口被永久锁死在全透明
    originalOpacities.set(window, window.opacity == 0.0 ? 1.0 : window.opacity);
  }
  if (window.opacity == 0.0) return;
  window.opacity = 0.0;
}
// restore opacity
function undoTransparency(window) {
  const originalOpacity = originalOpacities.get(window);
  if (typeof originalOpacity === "undefined") return;
  originalOpacities.delete(window);
  // 窗口被激活时，KWin 会先按窗口规则（如 opacityactive）改写透明度，
  // 此时当前值已不是脚本设置的 0，不能用缓存的旧值把它覆盖回去，
  // 否则窗口规则就失效了。
  if (window.opacity != 0.0) return;
  window.opacity = originalOpacity;
}

///////////////////////
// compute overlap
///////////////////////
function calculateOverlapPercentage(win1, win2) {
  const x_overlap = Math.max(
    0,
    Math.min(win1.x + win1.width, win2.x + win2.width) -
      Math.max(win1.x, win2.x),
  );
  const y_overlap = Math.max(
    0,
    Math.min(win1.y + win1.height, win2.y + win2.height) -
      Math.max(win1.y, win2.y),
  );
  const overlapArea = x_overlap * y_overlap;
  const win2Area = win2.width * win2.height;
  return (overlapArea / win2Area) * 100;
}

function overlap(win1, win2) {
  const overlapPercentage = calculateOverlapPercentage(win1, win2);
  return overlapPercentage >= config.overlapThreshold;
}
function overlapHorizontal(win1, win2) {
  return (win1.x <= win2.x && win1.x + win1.width > win2.x) ||
    (win2.x <= win1.x && win2.x + win2.width > win1.x);
}

function overlapVertical(win1, win2) {
  return (win1.y <= win2.y && win1.y + win1.height > win2.y) ||
    (win2.y <= win1.y && win2.y + win2.height > win1.y);
}

///////////////////////
// specify cases where not to check for overlap
///////////////////////

// KWin 6 的 RectF 不能可靠地用 != 比较，逐项比较几何值
function sameGeometry(a, b) {
  return a.x == b.x && a.y == b.y && a.width == b.width && a.height == b.height;
}

function ignoreWindow(win) {
  return !(win.onAllDesktops ||
    win.desktops.includes(workspace.currentDesktopForScreen(win.output))) ||
    // different desktop
    (config.ignoreNonnormal && !win.normalWindow) || // non-normal window
    (config.ignoreShell && // desktop shell window
      ["plasmashell", "krunner"].includes(String(win.resourceName)) &&
      !sameGeometry(
        win.frameGeometry,
        workspace.clientArea(KWin.FullScreenArea, win),
      )) ||
    win.desktopWindow || win.dock || // special window
    win.dndIcon || win.tooltip || win.onScreenDisplay ||
    win.notification || win.criticalNotification;
}

function ignoreFront(front) {
  return (config.excludeMode && config.excludeForeground &&
    config.excludedAppsForeground
      .includes(String(front.resourceClass))) || // application excluded
    (config.includeMode && config.includeForeground &&
      !config.includedAppsForeground
        .includes(String(front.resourceClass))); // application not included
}

function ignoreBack(back) {
  return (config.excludeMode && config.excludeBackground &&
    config.excludedAppsBackground
      .includes(String(back.resourceClass))) || // application excluded
    (config.includeMode && config.includeBackground &&
      !config.includedAppsBackground
        .includes(String(back.resourceClass))); // application not included
}

function ignoreOverlap(front, back) {
  return back == front || // self
    (config.ignoreTransient &&
      ((front.transient &&
        front.transientFor == back) ||
        (back.transient &&
          back.transientFor == front) ||
        (front.transient && back.transient &&
          front.transientFor == back.transientFor))); // transient window belonging to the same main window
}

///////////////////////
// pretty print window properties
///////////////////////

// stringify window object
function properties(window) {
  try {
    return JSON.stringify(window, undefined, 2);
  } catch (e) {
    return "<unserializable window>";
  }
}

// stringify window caption
function caption(window) {
  return window ? window.caption : window;
}

// stringify window geometry
function geometry(window) {
  return [
    "x:",
    window.x,
    window.width,
    window.x + window.width,
    "y:",
    window.y,
    window.height,
    window.y + window.height,
  ]
    .join(" ");
}
