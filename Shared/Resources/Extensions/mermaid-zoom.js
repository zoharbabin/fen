// Adds pan/zoom controls to each rendered Mermaid diagram, scoped to that diagram's own
// wrapper so multiple diagrams in one document zoom independently of each other and of the
// surrounding text (the font-size preference explicitly excludes diagrams from its scaling).

(function () {
  // Each zoom step multiplies the scale. There is no upper limit. The lower limit keeps the
  // diagram's longer side at least MIN_SIZE px, so it can't shrink out of sight.
  var STEP = 1.25;
  var MIN_SIZE = 64;
  // Zoom per pixel of modifier + scroll. 50px (a fast flick) is about one button step.
  var WHEEL_SENSITIVITY = Math.log(1.25) / 50;
  // The opening "fit" never enlarges a diagram beyond this, so a two-node diagram doesn't
  // become a billboard. The reader can still zoom past it.
  var MAX_FIT = 3;
  // The viewport never grows taller than this share of the window, so a diagram doesn't
  // open (or stay) bigger than the window. Fit and manual zoom both respect it.
  var MAX_HEIGHT_RATIO = 0.8;

  function clamp(value, min, max) {
    return Math.max(min, Math.min(max, value));
  }

  function setupDiagram(container) {
    var viewport = container.querySelector(".fen-mermaid-viewport");
    var pan = container.querySelector(".fen-mermaid-pan");
    var svg = pan && pan.querySelector("svg");
    if (!viewport || !pan || !svg) {
      return;
    }

    // Mermaid sizes the SVG as `width: 100%` capped by `max-width`, so small diagrams
    // never grow past their natural size. Pin the SVG to its natural pixel size instead
    // and let the pan div's `transform: scale()` do all sizing.
    // Only the live preview asks for this (`__fenMermaidFit`). Export, print and editor
    // snapshots keep Mermaid's own sizing.
    var fitEnabled = window.__fenMermaidFit === true;
    var box = svg.viewBox && svg.viewBox.baseVal;
    if (fitEnabled && box && box.width > 0 && box.height > 0) {
      svg.style.maxWidth = "none";
      svg.setAttribute("width", box.width);
      svg.setAttribute("height", box.height);
    }
    var naturalRect = svg.getBoundingClientRect();
    var naturalWidth = naturalRect.width;
    var naturalHeight = naturalRect.height;

    var scale = 1;
    var fitScale = 1;
    var autoFit = true;
    var originX = 0;
    var originY = 0;
    var isDragging = false;
    var startX = 0;
    var startY = 0;
    var lastViewportWidth = 0;
    var lastWindowHeight = 0;

    function minScale() {
      var longSide = Math.max(naturalWidth, naturalHeight);
      return longSide > 0 ? Math.min(MIN_SIZE / longSide, fitScale) : 0.01;
    }

    function apply() {
      pan.style.transform = "translate(" + originX + "px, " + originY + "px) scale(" + scale + ")";
      // Without fit (export, print, editor snapshots) the whole diagram always shows.
      var height = naturalHeight * scale;
      var capped = fitEnabled || !autoFit;
      viewport.style.height = (capped ? Math.min(height, window.innerHeight * MAX_HEIGHT_RATIO) : height) + "px";
    }

    // Largest scale at which the diagram fits inside both the viewport width and the
    // window height, up to MAX_FIT.
    function measureFit() {
      var width = viewport.getBoundingClientRect().width;
      lastViewportWidth = width;
      lastWindowHeight = window.innerHeight;
      if (!fitEnabled) {
        fitScale = 1;
      } else if (width > 0 && naturalWidth > 0 && naturalHeight > 0) {
        fitScale = Math.min(
          width / naturalWidth,
          (window.innerHeight * MAX_HEIGHT_RATIO) / naturalHeight,
          MAX_FIT
        );
      }
    }

    function fit() {
      measureFit();
      autoFit = true;
      scale = fitScale;
      // Center a diagram that is narrower than the viewport.
      originX = Math.max(0, (lastViewportWidth - naturalWidth * scale) / 2);
      originY = 0;
      apply();
    }

    function zoomBy(factor) {
      autoFit = false;
      scale = Math.max(scale * factor, minScale());
      apply();
    }

    // Keep the diagram fit to the window while the reader hasn't zoomed by hand.
    function onResize() {
      var width = viewport.getBoundingClientRect().width;
      if (width === lastViewportWidth && window.innerHeight === lastWindowHeight) {
        return;
      }
      if (autoFit) {
        fit();
      } else {
        measureFit();
        scale = Math.max(scale, minScale());
        apply();
      }
    }

    fit();
    window.addEventListener("resize", onResize);
    if (typeof ResizeObserver === "function") {
      new ResizeObserver(onResize).observe(viewport);
    }

    // A plain scroll belongs to the page. Zoom only on Cmd/Ctrl/Option + scroll, and scale
    // by the scroll distance so a trackpad's stream of small events zooms smoothly.
    viewport.addEventListener(
      "wheel",
      function (event) {
        if (!(event.ctrlKey || event.metaKey || event.altKey)) {
          return;
        }
        event.preventDefault();
        var delta = clamp(event.deltaY, -50, 50);
        zoomBy(Math.exp(-delta * WHEEL_SENSITIVITY));
      },
      { passive: false }
    );

    viewport.addEventListener("mousedown", function (event) {
      isDragging = true;
      startX = event.clientX - originX;
      startY = event.clientY - originY;
      viewport.classList.add("fen-mermaid-dragging");
    });

    window.addEventListener("mousemove", function (event) {
      if (!isDragging) {
        return;
      }
      originX = event.clientX - startX;
      originY = event.clientY - startY;
      apply();
    });

    window.addEventListener("mouseup", function () {
      isDragging = false;
      viewport.classList.remove("fen-mermaid-dragging");
    });

    var zoomInButton = container.querySelector(".fen-mermaid-zoom-in");
    var zoomOutButton = container.querySelector(".fen-mermaid-zoom-out");
    var fitButton = container.querySelector(".fen-mermaid-zoom-reset");
    if (zoomInButton) {
      zoomInButton.addEventListener("click", function () {
        zoomBy(STEP);
      });
    }
    if (zoomOutButton) {
      zoomOutButton.addEventListener("click", function () {
        zoomBy(1 / STEP);
      });
    }
    if (fitButton) {
      fitButton.addEventListener("click", fit);
    }
  }

  // Called by mermaid.init.js once every diagram's SVG and wrapper controls exist.
  window.__fenSetupMermaidZoom = function () {
    var containers = document.querySelectorAll(".fen-mermaid-container");
    for (var i = 0; i < containers.length; i++) {
      setupDiagram(containers[i]);
    }
  };
})();
