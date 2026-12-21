# Caddy serves the files because the hero video needs byte-range requests, which Safari insists on.
FROM caddy:2-alpine
WORKDIR /site
# The disk image is optional: the pattern matches nothing until scripts/make-dmg.sh has made one.
COPY index.html gizlilik.html site.css site.js favicon.svg hero.webm hero.mov hero.webp RemoteMac.dm[g] ./
EXPOSE 47830
CMD ["caddy", "file-server", "--root", "/site", "--listen", ":47830"]
