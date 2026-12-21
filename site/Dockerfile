FROM caddy:2-alpine
WORKDIR /site
# public/ is what site/build.py writes: every language's pages, the pictures and, when there is one, the disk image.
COPY public/ ./
EXPOSE 47830
CMD ["caddy", "file-server", "--root", "/site", "--listen", ":47830"]
