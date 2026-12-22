(function () {
  // The Mac download is offered only while the disk image is actually on the server.
  var download = document.querySelector("[data-download]");
  if (download && window.fetch) {
    fetch(download.getAttribute("href"), { method: "HEAD" }).then(function (reply) {
      if (reply.ok) download.hidden = false;
    }).catch(function () {});
  }

  // The page a pairing link opens. Everything it needs is after the #, which never reaches a server; it is read
  // here and only ever written into the page as text.
  if (/\/pair\/?$/.test(location.pathname)) {
    var fields = new URLSearchParams(location.hash.slice(1));
    var name = fields.get("n") || "";
    var valid = /^[A-Za-z0-9.-]{1,253}$/.test(name) && /^[A-Z2-7]{4}(-[A-Z2-7]{1,4}){9,15}$/.test(fields.get("k") || "");
    Array.prototype.forEach.call(document.querySelectorAll("[data-valid]"), function (element) { element.hidden = !valid; });
    Array.prototype.forEach.call(document.querySelectorAll("[data-invalid]"), function (element) { element.hidden = valid; });
    if (valid) {
      var shown = document.querySelector("[data-name]");
      if (shown) shown.textContent = name.replace(/\.local$/, "");
      var open = document.querySelector("[data-open]");
      if (open) open.href = "remotemac://pair?" + location.hash.slice(1);
      var copy = document.querySelector("[data-copy-page]");
      // The one address the apps read, whatever language this page is in.
      if (copy) copy.setAttribute("data-copy", location.origin + "/pair#" + location.hash.slice(1));
    }
    // Another language keeps the link.
    Array.prototype.forEach.call(document.querySelectorAll(".lang a[hreflang]"), function (link) {
      link.href = link.getAttribute("href") + location.hash;
    });
  }

  // Install commands copy with one click; the button says so for a moment. Without the clipboard API (or its
  // permission) the older copy command does it from a hidden text field.
  function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      return navigator.clipboard.writeText(text).catch(function () { return fallback(text); });
    }
    return fallback(text);
  }
  function fallback(text) {
    return new Promise(function (resolve, reject) {
      var field = document.createElement("textarea");
      field.value = text;
      field.setAttribute("readonly", "");
      field.style.position = "fixed";
      field.style.opacity = "0";
      document.body.appendChild(field);
      field.select();
      var done = false;
      try { done = document.execCommand("copy"); } catch (error) {}
      document.body.removeChild(field);
      done ? resolve() : reject();
    });
  }
  Array.prototype.forEach.call(document.querySelectorAll("[data-copy]"), function (button) {
    var label = button.textContent;
    button.addEventListener("click", function () {
      copyText(button.getAttribute("data-copy")).then(function () {
        button.textContent = button.getAttribute("data-copied");
        button.classList.add("done");
        setTimeout(function () { button.textContent = label; button.classList.remove("done"); }, 1600);
      }).catch(function () {});
    });
  });

  // A language picked by hand is remembered; without one, the front page follows the browser once.
  var links = document.querySelectorAll(".lang a[hreflang]");
  var remembered = null;
  try { remembered = localStorage.getItem("language"); } catch (error) {}
  Array.prototype.forEach.call(links, function (link) {
    link.addEventListener("click", function () {
      try { localStorage.setItem("language", link.hreflang); } catch (error) {}
    });
  });
  // The front page and the pairing page follow the browser's language once; the pairing link comes along.
  var front = location.pathname === "/" || /^\/pair\/?$/.test(location.pathname);
  if (!front || remembered) return;
  var wanted = navigator.languages || [navigator.language || ""];
  for (var i = 0; i < wanted.length; i++) {
    var want = wanted[i].toLowerCase();
    if (want === "en" || want.indexOf("en-") === 0) return;
    for (var j = 0; j < links.length; j++) {
      var code = links[j].hreflang.toLowerCase();
      // "pt-PT" finds "pt-BR", "zh-CN" finds "zh-Hans"; Traditional Chinese is left on English.
      var same = want === code || want.indexOf(code + "-") === 0 || (code.split("-")[0] === want.split("-")[0] && !/^zh-(hant|tw|hk|mo)/.test(want));
      if (same && code !== "en") {
        try { localStorage.setItem("language", links[j].hreflang); } catch (error) {}
        location.replace(links[j].getAttribute("href").split("#")[0] + location.hash);
        return;
      }
    }
  }
})();
