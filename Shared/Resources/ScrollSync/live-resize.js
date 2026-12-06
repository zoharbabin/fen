// Keeps a large page from reflowing on every frame of a window or split-divider drag.
//
// Laying out a big note again at a new width takes over 100 ms (about 60,000 nodes), so a drag
// at 60 Hz can't repaint and the preview shows stale or blank areas until the drag stops. The
// native side calls `hold()` on every frame change of the preview. The first call pins <html>
// to the width the page last laid out at, so the later frames cost almost nothing. When the
// calls stop, the pin is removed and the page reflows once, at the final width.
//
// The page can't do this by itself: WebKit lays out first and sends the `resize` event after,
// so by then the cost is already paid. `hold()` has to arrive from the native side, which sees
// the frame change before the page does.
//
// A small page is never held, and neither is a layout that doesn't follow the viewport width
// (a theme's fixed column). Holding that one would only shift the column's centering during
// the drag. The page learns which case it is from the `resize` events it gets when not held.
(function () {
  var MIN_ELEMENTS = 6000; // roughly 15 ms of layout
  var SETTLE_MS = 120; // quiet time that ends a drag
  var root = document.documentElement;
  var held = false;
  var timer = null;
  var settledWidth = null;
  var settledBodyWidth = null;
  var followsViewport = true; // until a resize event shows the body's width doesn't change
  var savedWidth = "";
  var savedOverflowX = "";

  function remember() {
    settledWidth = root.getBoundingClientRect().width;
    settledBodyWidth = document.body.getBoundingClientRect().width;
  }

  function release() {
    timer = null;
    held = false;
    root.style.width = savedWidth;
    root.style.overflowX = savedOverflowX;
    var rootBefore = settledWidth;
    var bodyBefore = settledBodyWidth;
    remember(); // the one reflow at the final width
    // Learn from this drag: the viewport moved, did the body follow? A drag that ends where it
    // began says nothing, so it leaves the answer as it was.
    if (rootBefore !== null && Math.abs(settledWidth - rootBefore) > 1) {
      followsViewport = Math.abs(settledBodyWidth - bodyBefore) > 0.5;
    }
  }

  function hold() {
    if (!held) {
      if (!followsViewport || settledWidth === null ||
          document.getElementsByTagName("*").length < MIN_ELEMENTS) {
        return false;
      }
      savedWidth = root.style.width;
      savedOverflowX = root.style.overflowX;
      root.style.width = settledWidth + "px";
      root.style.overflowX = "hidden"; // a narrower window must not flash a scrollbar
      held = true;
    }
    if (timer !== null) {
      clearTimeout(timer);
    }
    timer = setTimeout(release, SETTLE_MS);
    return true;
  }

  window.addEventListener("load", remember, false);
  window.addEventListener(
    "resize",
    function () {
      if (held || settledBodyWidth === null) {
        return;
      }
      // Not held, so this layout already ran. If the body didn't change width, the layout
      // doesn't follow the viewport and a later drag needs no hold.
      var bodyWidth = document.body.getBoundingClientRect().width;
      followsViewport = Math.abs(bodyWidth - settledBodyWidth) > 0.5;
      settledBodyWidth = bodyWidth;
      settledWidth = root.getBoundingClientRect().width;
    },
    false
  );

  window.__fenLiveResize = {
    hold: hold,
    isHeld: function () {
      return held;
    },
    // The viewport width the page last laid out at. Exposed for the tests.
    settledWidth: function () {
      return settledWidth;
    },
  };
})();
