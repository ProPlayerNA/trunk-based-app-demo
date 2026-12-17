FROM python:3.15-slim
# The commit is baked in at build time, so the image always knows where it came from.
ARG GIT_SHA=unknown
ENV GIT_SHA=$GIT_SHA PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /srv
COPY app/ app/
USER 65534:65534
EXPOSE 8080
CMD ["python", "-m", "app.server"]
