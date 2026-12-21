// The Mac download is offered only while the disk image is actually on the server.
(function () {
  var download = document.querySelector("[data-download]");
  if (!download || !window.fetch) return;
  fetch(download.getAttribute("href"), { method: "HEAD" }).then(function (reply) {
    if (reply.ok) download.hidden = false;
  }).catch(function () {});
})();
