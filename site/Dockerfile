FROM python:3.13-alpine
WORKDIR /site
COPY index.html gizlilik.html site.css favicon.svg ./
USER nobody
EXPOSE 47830
CMD ["python3", "-m", "http.server", "47830", "--bind", "0.0.0.0"]
