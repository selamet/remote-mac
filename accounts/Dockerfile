FROM python:3.13-alpine
WORKDIR /app
COPY accounts_server.py .
RUN mkdir /data && chown nobody /data
USER nobody
ENV ACCOUNTS_DB=/data/accounts.db
EXPOSE 47820/tcp
CMD ["python", "-u", "accounts_server.py"]
