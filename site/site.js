// Small touches only; the page reads the same without any of this.
(function () {
  var root = document.documentElement;
  root.classList.add("js");

  // The scene is a see-through video. Safari plays that as HEVC, the others as VP9.
  var scene = document.querySelector(".scene");
  if (scene) {
    var ua = navigator.userAgent;
    var safari = /Safari\//.test(ua) && !/Chrome|Chromium|Android|Edg\//.test(ua);
    var still = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!still) {
      scene.src = safari ? "hero.mov" : "hero.webm";
      var play = scene.play();
      if (play && play.catch) play.catch(function () {});
    }
    // The scene leans a little towards the pointer.
    if (!still && window.matchMedia("(pointer: fine)").matches) {
      window.addEventListener("pointermove", function (event) {
        var x = event.clientX / window.innerWidth - 0.5, y = event.clientY / window.innerHeight - 0.5;
        scene.style.setProperty("--tx", (x * -18).toFixed(1) + "px");
        scene.style.setProperty("--ty", (y * -12).toFixed(1) + "px");
      }, { passive: true });
    }
  }

  // The Mac download is offered only while the disk image is actually on the server.
  var download = document.querySelector("[data-download]");
  if (download && window.fetch) {
    fetch(download.getAttribute("href"), { method: "HEAD" }).then(function (reply) {
      if (reply.ok) download.hidden = false;
    }).catch(function () {});
  }

  var waiting = document.querySelectorAll(".reveal, .reveal-group");
  if (!("IntersectionObserver" in window)) {
    waiting.forEach(function (el) { el.classList.add("in"); });
    return;
  }
  var watcher = new IntersectionObserver(function (entries) {
    entries.forEach(function (entry) {
      if (entry.isIntersecting) { entry.target.classList.add("in"); watcher.unobserve(entry.target); }
    });
  }, { rootMargin: "0px 0px -8% 0px", threshold: 0.08 });
  waiting.forEach(function (el) { watcher.observe(el); });
})();
