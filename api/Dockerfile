FROM python:3.12-slim
WORKDIR /srv
COPY api/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY api/app ./app
COPY pwa ./pwa
ENV LIFTLOG_DB=/data/liftlog.db LIFTLOG_PWA=/srv/pwa
RUN useradd -u 10001 -M liftlog && mkdir -p /data && chown liftlog /data
USER liftlog
EXPOSE 8080
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8080", "--proxy-headers", "--forwarded-allow-ips", "*"]
