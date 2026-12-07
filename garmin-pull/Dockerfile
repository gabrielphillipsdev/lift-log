FROM python:3.12-slim
WORKDIR /srv
COPY garmin-pull/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY garmin-pull/pull.py .
RUN useradd -u 10002 -M pull && mkdir -p /tokens && chown pull /tokens
USER pull
CMD ["python", "-u", "pull.py", "loop"]
