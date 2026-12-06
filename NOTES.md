# TaskPulse Capstone Notes

## SDLC table

| Stage   | What happens in TaskPulse                          | Tool                          |
|---------|----------------------------------------------------|-------------------------------|
| Plan    | Capstone task doc, time-boxed blocks, PRs          | GitHub                        |
| Code    | Feature branches, short imperative commits         | Git                           |
| Build   | Multi-stage image tagged with version and commit   | Docker, Jenkins               |
| Test    | pytest on 2 Python versions, config validation     | GitHub Actions                |
| Release | Git tag plus image pushed to the local registry    | Git tags, local registry      |
| Deploy  | Rolling update, one replica at a time, health gate | Jenkins, deploy.sh, Compose   |
| Operate | Cron health check, logs, rollback, incident notes  | cron, nginx logs, rollback.sh |

## Block 1 proof

- git ls-files shows only .env.example as an env file (no secrets tracked)
- .gitignore covers .env*, certs/, *.pem, *.key, logs/, *.log

## Block 2: Host preparation

### Permission matrix (owner group mode path)
```
deployer taskpulse 750 /opt/taskpulse
deployer taskpulse 750 /opt/taskpulse/config
deployer taskpulse 750 /opt/taskpulse/scripts
deployer taskpulse 750 /opt/taskpulse/logs
```
Mode 750 = owner full access, group read/enter, others nothing. No chmod 777 used.

### Firewall (ufw status)
```
Status: active
Logging: on (low)
Default: deny (incoming), allow (outgoing), deny (routed)
New profiles: skip

To                         Action      From
--                         ------      ----
22/tcp                     ALLOW IN    Anywhere                  
80/tcp                     ALLOW IN    Anywhere                  
443/tcp                    ALLOW IN    Anywhere                  
22/tcp (v6)                ALLOW IN    Anywhere (v6)             
80/tcp (v6)                ALLOW IN    Anywhere (v6)             
443/tcp (v6)               ALLOW IN    Anywhere (v6)             

```

### Cron job for deployer (crontab -l)
```
* * * * * /opt/taskpulse/scripts/healthcheck.sh
```

### Health log so far (failures expected: stack not deployed yet)
```
2026-12-05 07:53:23 FAIL http=000 https://taskpulse.local/health
2026-12-05 07:56:01 FAIL http=000 https://taskpulse.local/health
2026-12-05 07:57:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 07:58:01 FAIL http=000 https://taskpulse.local/health
2026-12-05 07:59:01 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:00:01 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:01:01 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:02:03 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:03:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:04:01 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:05:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:06:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:07:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:08:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:09:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:10:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:11:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:12:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:13:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:14:01 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:15:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:16:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:17:02 FAIL http=000 https://taskpulse.local/health
2026-12-05 08:18:02 FAIL http=000 https://taskpulse.local/health
```

### Troubleshooting ladder: "the site does not open"

**Rung 1, name resolution**
```
$ getent hosts taskpulse.local
127.0.0.1       taskpulse.local
```
**Rung 2, host reachable**
```
$ ping -c 2 127.0.0.1
PING 127.0.0.1 (127.0.0.1) 56(84) bytes of data.
64 bytes from 127.0.0.1: icmp_seq=1 ttl=64 time=0.432 ms
64 bytes from 127.0.0.1: icmp_seq=2 ttl=64 time=0.057 ms

--- 127.0.0.1 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1042ms
rtt min/avg/max/mdev = 0.057/0.244/0.432/0.187 ms
```
**Rung 3, anything listening on 80/443**
```
$ sudo ss -tulpn | grep -E ":(80|443)\b"
nothing listening on 80 or 443
```
**Rung 4, firewall allows 80/443**
```
$ sudo ufw status | grep -E "80|443"
80/tcp                     ALLOW       Anywhere                  
443/tcp                    ALLOW       Anywhere                  
80/tcp (v6)                ALLOW       Anywhere (v6)             
443/tcp (v6)               ALLOW       Anywhere (v6)             
```
**Rung 5, service running**
```
$ docker ps
CONTAINER ID   IMAGE     COMMAND   CREATED   STATUS    PORTS     NAMES
```
**Rung 6, application layer**
```
$ curl -sk -m 5 https://taskpulse.local/health
curl exit code: 7
```

**Diagnosis:** name, network and firewall are healthy (rungs 1, 2, 4). The first failing rung is 3: nothing listens on port 443, and docker ps is empty (rung 5), so the stack is simply not deployed yet. Rung 6 failed in about 2 ms with connection refused, which means no listener. A firewall drop would have hung until the timeout instead.

## Block 3: The image

### Size, layers and non-root user
```
$ docker image ls taskpulse
IMAGE             ID             DISK USAGE   CONTENT SIZE   EXTRA
taskpulse:1.0.0   0d2a90c376f7        201MB         49.3MB        
$ docker history taskpulse:1.0.0
IMAGE          CREATED          CREATED BY                                      SIZE      COMMENT
0d2a90c376f7   34 seconds ago   CMD ["gunicorn" "--bind" "0.0.0.0:5000" "--w…   0B        buildkit.dockerfile.v0
<missing>      34 seconds ago   EXPOSE [5000/tcp]                               0B        buildkit.dockerfile.v0
<missing>      34 seconds ago   USER app                                        0B        buildkit.dockerfile.v0
<missing>      34 seconds ago   COPY --chown=app:app app/ . # buildkit          16.4kB    buildkit.dockerfile.v0
<missing>      18 hours ago     WORKDIR /app                                    8.19kB    buildkit.dockerfile.v0
<missing>      18 hours ago     COPY /opt/venv /opt/venv # buildkit             11.4MB    buildkit.dockerfile.v0
<missing>      18 hours ago     RUN |2 APP_VERSION=1.0.0 GIT_COMMIT=d32ac98 …   28.7kB    buildkit.dockerfile.v0
<missing>      18 hours ago     RUN |2 APP_VERSION=1.0.0 GIT_COMMIT=d32ac98 …   41kB      buildkit.dockerfile.v0
<missing>      18 hours ago     ENV PATH=/opt/venv/bin:/usr/local/bin:/usr/l…   0B        buildkit.dockerfile.v0
<missing>      18 hours ago     LABEL org.opencontainers.image.version=1.0.0…   0B        buildkit.dockerfile.v0
<missing>      18 hours ago     ARG GIT_COMMIT=d32ac98                          0B        buildkit.dockerfile.v0
<missing>      18 hours ago     ARG APP_VERSION=1.0.0                           0B        buildkit.dockerfile.v0
<missing>      22 months ago    CMD ["python3"]                                 0B        buildkit.dockerfile.v0
<missing>      22 months ago    RUN /bin/sh -c set -eux;  for src in idle3 p…   16.4kB    buildkit.dockerfile.v0
<missing>      22 months ago    RUN /bin/sh -c set -eux;   savedAptMark="$(a…   45.1MB    buildkit.dockerfile.v0
<missing>      22 months ago    ENV PYTHON_SHA256=c909157bb25ec114e5869124cc…   0B        buildkit.dockerfile.v0
<missing>      22 months ago    ENV PYTHON_VERSION=3.12.8                       0B        buildkit.dockerfile.v0
<missing>      22 months ago    ENV GPG_KEY=7169605F62C751356D054A26A821E680…   0B        buildkit.dockerfile.v0
<missing>      22 months ago    RUN /bin/sh -c set -eux;  apt-get update;  a…   10.4MB    buildkit.dockerfile.v0
<missing>      22 months ago    ENV LANG=C.UTF-8                                0B        buildkit.dockerfile.v0
<missing>      22 months ago    ENV PATH=/usr/local/bin:/usr/local/sbin:/usr…   0B        buildkit.dockerfile.v0
<missing>      22 months ago    # debian.sh --arch 'amd64' out/ 'bookworm' '…   85.2MB    debuerreotype 0.15
$ docker run --rm taskpulse:1.0.0 id
uid=999(app) gid=999(app) groups=999(app)
```
Layers add up to about 152 MB uncompressed; compressed size is about 49 MB. Base image is pinned (python:3.12.8-slim-bookworm). Final stage runs as user app (uid 999).

### Layer cache proof (one-line code change, dependencies not reinstalled)
```
#6 CACHED
#7 [builder 4/5] COPY app/requirements.txt .
#7 CACHED
#8 [builder 5/5] RUN pip install --no-cache-dir -r requirements.txt  && pip uninstall -y pip  && find /opt/venv -type d -name __pycache__ -prune -exec rm -rf {} +
#8 CACHED
#9 [stage-1 4/6] COPY --from=builder /opt/venv /opt/venv
#9 CACHED
#10 CACHED
#11 CACHED
#12 CACHED
#13 CACHED
#14 [stage-1 6/6] COPY --chown=app:app app/ .
```
The pip install step is CACHED because requirements.txt is copied before the code, so only the COPY app/ layer and later ones rebuild.

### Health endpoint against a throwaway database
```
=== DB up ===
HTTP/1.1 200 OK
{"db":"up","status":"ok"}
=== DB stopped ===
HTTP/1.1 503 SERVICE UNAVAILABLE
{"db":"down","status":"error"}
```
/health returns 200 while the database answers and 503 when it is down. Jenkins will use this answer as the deploy gate in Block 8.

## Block 4: The Compose stack

### Stack status (compose.yaml: db + api-a + api-b, edge-net + internal data-net, volume pgdata)
```
$ docker compose config -q
config OK
$ docker compose ps
NAME                IMAGE             COMMAND                  SERVICE   CREATED         STATUS                   PORTS
taskpulse-api-a-1   taskpulse:1.0.0   "gunicorn --bind 0.0…"   api-a     4 minutes ago   Up 4 minutes (healthy)   5000/tcp
taskpulse-api-b-1   taskpulse:1.0.0   "gunicorn --bind 0.0…"   api-b     4 minutes ago   Up 4 minutes (healthy)   5000/tcp
taskpulse-db-1      postgres:16.6     "docker-entrypoint.s…"   db        4 minutes ago   Up 4 minutes (healthy)   5432/tcp
$ docker network inspect (internal flags)
data-net internal: true
edge-net internal: false
```
Database has no published port and sits only on the internal data-net. Both APIs use the same image (taskpulse:1.0.0, pinned, never latest), healthchecks, restart policy unless-stopped, limits 256 MB / 0.5 CPU. Secrets live only in .env (git-ignored); .env.example is committed.

### Persistence proof
Created three tasks (ids 1 to 3) through api-a, ran docker compose down (without -v), confirmed the volume still exists, ran docker compose up -d, and read the tasks back through api-b:
```
$ docker volume ls | grep pgdata
local     taskpulse_pgdata
$ GET /api/tasks via api-b
[{"created_at":"2026-12-06T10:16:02.526695+00:00","id":1,"title":"first task"},{"created_at":"2026-12-06T10:16:05.371521+00:00","id":2,"title":"second task"},{"created_at":"2026-12-06T10:16:07.525396+00:00","id":3,"title":"third task"}]

```
docker compose down -v would also have deleted the named volume pgdata, so the database files and all three tasks would have been lost permanently. Plain down removes only containers and networks.

### Isolation proof
```
1. edge-net-only container to db by name:
socket.gaierror: [Errno -3] Temporary failure in name resolution
2. edge-net-only container to db by IP (172.22.0.2):
TimeoutError: timed out
3. api-a (edge-net + data-net) to db by name:
CONNECTED
4. host machine to 127.0.0.1:5432:
not reachable from host
```
Only containers attached to data-net can reach the database. A container on edge-net alone (the position nginx will have) cannot, by name or by IP.
