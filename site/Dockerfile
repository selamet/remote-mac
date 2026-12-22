FROM caddy:2-alpine
WORKDIR /site
# public/ is what site/build.py writes: every language's pages, the pictures and, when there is one, the disk image.
COPY public/ ./
COPY Caddyfile /etc/caddy/Caddyfile
EXPOSE 47830
CMD ["caddy", "run", "--config", "/etc/caddy/Caddyfile", "--adapter", "caddyfile"]
