FROM python:3.13-alpine
WORKDIR /app
COPY relay_server.py .
USER nobody
EXPOSE 47810/tcp 47811/udp
CMD ["python", "-u", "relay_server.py"]
