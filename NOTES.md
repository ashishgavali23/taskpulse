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

## Block 5: Nginx reverse proxy

### Setup
nginx/nginx.conf is mounted read-only into nginx:1.27.3-alpine (compose.yaml). It has an upstream with api-a and api-b, forwarded headers (Host, X-Real-IP, X-Forwarded-For, X-Forwarded-Proto), explicit proxy timeouts, retry on error/timeout/502/503, HTTPS with a self-signed certificate for taskpulse.local (private key stays in git-ignored certs/), a 301 redirect from port 80, rate limiting of /api/ at 10 r/s (burst 5) answered with 429, and an access log that includes upstream=$upstream_addr. Ports are bound to 127.0.0.1. nginx -t was run before every reload.

### Live checks
```
$ curl -sk -i https://taskpulse.local/health
HTTP/1.1 200 OK
{"db":"up","status":"ok"}
$ curl -s -i http://taskpulse.local
HTTP/1.1 301 Moved Permanently
Location: https://taskpulse.local/
$ 20 requests to /api/version, count per hostname
     10 "hostname":"67b6d46c207e"
     10 "hostname":"ea33a89a8ca5"
$ nginx access log (which replica served each request)
172.21.0.1 [06/Dec/2026:15:44:06 +0000] "GET /api/version HTTP/1.1" 200 upstream=172.21.0.3:5000 rt=0.004
172.21.0.1 [06/Dec/2026:15:44:07 +0000] "GET /api/version HTTP/1.1" 200 upstream=172.21.0.2:5000 rt=0.009
172.21.0.1 [06/Dec/2026:15:44:07 +0000] "GET /api/version HTTP/1.1" 200 upstream=172.21.0.3:5000 rt=0.009
172.21.0.1 [06/Dec/2026:15:44:07 +0000] "GET /api/version HTTP/1.1" 200 upstream=172.21.0.2:5000 rt=0.004
$ 100 fast requests, count per status
     44 200
     56 429
```

### Fault drill 1: both APIs stopped
```
=== 1. Break it: stop both APIs ===
 Container taskpulse-api-a-1 Stopping 
 Container taskpulse-api-b-1 Stopping 
 Container taskpulse-api-a-1 Stopped 
 Container taskpulse-api-b-1 Stopped 
=== 2. Symptom ===
HTTP/1.1 504 Gateway Time-out
=== 3. Evidence: container status ===
NAME                IMAGE                 COMMAND                  SERVICE   CREATED       STATUS                 PORTS
taskpulse-db-1      postgres:16.6         "docker-entrypoint.s…"   db        5 hours ago   Up 5 hours (healthy)   5432/tcp
taskpulse-nginx-1   nginx:1.27.3-alpine   "/docker-entrypoint.…"   nginx     5 hours ago   Up 5 hours (healthy)   127.0.0.1:80->80/tcp, 127.0.0.1:443->443/tcp
=== 4. Evidence: nginx log ===
2026/12/06 15:36:04 [error] 1807#1807: *561 upstream timed out (110: Operation timed out) while connecting to upstream, client: 172.21.0.1, server: taskpulse.local, request: "GET /health HTTP/1.1", upstream: "http://172.21.0.2:5000/health", host: "taskpulse.local"
2026/12/06 15:36:04 [error] 1807#1807: *561 no live upstreams while connecting to upstream, client: 172.21.0.1, server: taskpulse.local, request: "GET /health HTTP/1.1", upstream: "http://taskpulse_api/health", host: "taskpulse.local"
172.21.0.1 [06/Dec/2026:15:36:04 +0000] "GET /health HTTP/1.1" 502 upstream=172.21.0.2:5000, taskpulse_api rt=3.005
2026/12/06 15:36:06 [warn] 1807#1807: *559 upstream server temporarily disabled while connecting to upstream, client: 172.21.0.1, server: taskpulse.local, request: "GET /api/version HTTP/1.1", upstream: "http://172.21.0.2:5000/api/version", host: "taskpulse.local"
2026/12/06 15:36:06 [error] 1807#1807: *559 upstream timed out (110: Operation timed out) while connecting to upstream, client: 172.21.0.1, server: taskpulse.local, request: "GET /api/version HTTP/1.1", upstream: "http://172.21.0.2:5000/api/version", host: "taskpulse.local"
172.21.0.1 [06/Dec/2026:15:36:06 +0000] "GET /api/version HTTP/1.1" 504 upstream=172.21.0.3:5000, 172.21.0.2:5000 rt=6.005
=== 5. Recover: start the APIs again ===
 Container taskpulse-db-1 Waiting 
 Container taskpulse-db-1 Healthy 
 Container taskpulse-api-b-1 Starting 
 Container taskpulse-api-a-1 Starting 
 Container taskpulse-api-b-1 Started 
 Container taskpulse-api-a-1 Started 
NAME                IMAGE                 COMMAND                  SERVICE   CREATED       STATUS                    PORTS
taskpulse-api-a-1   taskpulse:1.0.0       "gunicorn --bind 0.0…"   api-a     5 hours ago   Up 20 seconds (healthy)   5000/tcp
taskpulse-api-b-1   taskpulse:1.0.0       "gunicorn --bind 0.0…"   api-b     5 hours ago   Up 21 seconds (healthy)   5000/tcp
taskpulse-db-1      postgres:16.6         "docker-entrypoint.s…"   db        5 hours ago   Up 5 hours (healthy)      5432/tcp
taskpulse-nginx-1   nginx:1.27.3-alpine   "/docker-entrypoint.…"   nginx     5 hours ago   Up 5 hours (healthy)      127.0.0.1:80->80/tcp, 127.0.0.1:443->443/tcp
=== 6. Test BEFORE any reload ===
HTTP/1.1 200 OK
```
Diagnosis: nginx and db stayed healthy while api-a and api-b were gone (docker compose ps), so the fault is behind nginx. The log line upstream timed out (110) while connecting to upstream shows nginx could not reach the replicas; after both failed, no live upstreams produced a 502, and a request that tried both replicas ended in 504 after 6 s (two 3 s connect timeouts). Stopped containers do not refuse connections, they just do not answer, which is why it was a timeout. After docker compose start the site returned 200 without a reload because stop/start keeps the container IPs. nginx resolves api-a and api-b only at start-up, so a recreated container with a new IP needs nginx -t followed by nginx -s reload; deploy.sh must do this.

### Fault drill 2: missing semicolon (tested on a copy, live site untouched)
```
$ diff nginx/nginx.conf /tmp/broken.conf
52c52
<         proxy_read_timeout    10s;
---
>         proxy_read_timeout    10s
$ nginx -t on the broken copy
nginx: [emerg] invalid number of arguments in "proxy_read_timeout" directive in /etc/nginx/nginx.conf:55
nginx: configuration file /etc/nginx/nginx.conf test failed
$ live site still answers
HTTP/1.1 200 OK
{"db":"up","status":"ok"}
```
Diagnosis: nginx -t names the directive (proxy_read_timeout) and reports the line after the missing semicolon (55 instead of 52), because it keeps reading the next lines as more arguments. Result: test failed, so no reload is done.

### Incident: taskpulse.local stopped resolving
After the stack was up, every request failed with http=000 and nginx logged nothing. Ladder: rung 1 failed (getent hosts printed nothing and /etc/hosts had no taskpulse line), rung 2 passed (curl -k https://127.0.0.1/health returned 200), rung 3 passed (ss showed 127.0.0.1:80 and :443 listening). Cause: WSL regenerated /etc/hosts and removed the entry. Fix: re-added 127.0.0.1 taskpulse.local. Prevention: set generateHosts = false under [network] in /etc/wsl.conf (takes effect after a WSL restart).

### Health log after the fix
```
2026-12-06 15:42:01 OK   http=200 https://taskpulse.local/health
2026-12-06 15:43:01 OK   http=200 https://taskpulse.local/health
2026-12-06 15:44:02 OK   http=200 https://taskpulse.local/health
```

## Block 6: GitHub Actions

### Workflow
.github/workflows/ci.yml runs on pushes to main and on every pull request. Job test uses a matrix of Python 3.11 and 3.12 (two parallel runs) with a pip cache. Job build builds the image without pushing it and runs only if test passed (needs: test). Job validate-config runs docker compose config -q and nginx -t. All actions are pinned to exact versions (actions/checkout@v4.2.2, actions/setup-python@v5.3.0).

### Trap: nginx -t and the upstream names
Without the containers, nginx -t fails with: host not found in upstream "api-a:5000". Fix: run nginx in a throwaway container with --add-host api-a:127.0.0.1 --add-host api-b:127.0.0.1, which writes fake entries into that container's own /etc/hosts, and a throwaway certificate generated with openssl in the job. Nothing needs to be running.

### Blocked merge proof
A ruleset on main requires a pull request and the four checks (test 3.11, test 3.12, build, validate-config). PR #7 added a deliberately failing test (assert 1 + 1 == 3). Result: both test runs failed, build was skipped, validate-config passed, and the Merge pull request button was disabled (screenshot kept). After removing the failing test all checks turned green and the merge was allowed.

## Block 7: Jenkins pipeline

### Setup
Local registry registry:2.8.3 on 127.0.0.1:5000 with volume registry_data. Jenkins runs as taskpulse-jenkins:2.541.3 (built from jenkins/Dockerfile: pinned jenkins/jenkins:2.541.3-lts-jdk17 plus the Docker CLI and Compose plugin) on 127.0.0.1:8081 with the persistent jenkins_home volume from Module 9, the host Docker socket, extra groups 1001 (docker) and 1002 (taskpulse), and /opt/taskpulse mounted at the same path. A multibranch pipeline on the GitHub repository polls every 2 minutes because a webhook cannot reach a local Jenkins.

### What mounting the Docker socket allows
1. Mounting /var/run/docker.sock lets anything inside the Jenkins container send commands to the host Docker daemon: start or stop any container, mount any host path and run privileged containers, which is effectively root on the host.
2. So anyone who can edit a Jenkinsfile or run a job can take over the machine; there is no isolation boundary between Jenkins and the host.
3. It is acceptable only here because this is a local lab: Jenkins listens on 127.0.0.1 only, there is one trusted user and no production data. Real setups use rootless or remote build agents, BuildKit or Kaniko, or a restricted Docker API.

### Traps
- Bind-mount paths are resolved by the host Docker daemon, not by the Jenkins container, so the workspace path does not exist for the daemon. The Test and Config checks stages use docker create plus docker cp, which streams files through the Docker API.
- The stock Jenkins image has no Docker CLI, hence the custom image.

### Pipeline
Stages: Checkout, Test, Build, Config checks, Push to local registry, Deploy (main only), Smoke test, plus post blocks. Images are tagged BUILD_NUMBER-SHORT_COMMIT, never latest. The database password is bound with withCredentials from the Jenkins credentials store (ID taskpulse-db-password); the job only prints its length, and Jenkins would mask the value as **** if it were printed.

### Green builds: images in the registry
$ curl -s http://127.0.0.1:5000/v2/taskpulse/tags/list
{"name":"taskpulse","tags":["1.0.0","2-2d661ab","1-2d661ab"]}

Builds 1 and 2 of feature/jenkins-pipeline passed every stage; each build pushed one image.

### Red build on purpose (branch feature/jenkins-red-demo)
A missing semicolon was committed in nginx/nginx.conf. Key lines of the console log:

[8m[0m[Pipeline] { (Config checks)
2026/12/08 04:37:04 [emerg] 1#1: invalid number of arguments in "proxy_read_timeout" directive in /etc/nginx/nginx.conf:55
nginx: [emerg] invalid number of arguments in "proxy_read_timeout" directive in /etc/nginx/nginx.conf:55
nginx: configuration file /etc/nginx/nginx.conf test failed
Stage "Push to local registry" skipped due to earlier failure(s)
Stage "Deploy" skipped due to earlier failure(s)
Stage "Smoke test" skipped due to earlier failure(s)
Pipeline FAILED on branch feature/jenkins-red-demo
ERROR: script returned exit code 1
Finished: FAILURE
Builds 1 and 2 of feature/jenkins-pipeline passed every stage; each build pushed one image.

### Red build on purpose (branch feature/jenkins-red-demo)
A missing semicolon was committed in nginx/nginx.conf. Key lines of the console log:
[8m[0m[Pipeline] { (Config checks)
2026/12/08 04:37:04 [emerg] 1#1: invalid number of arguments in "proxy_read_timeout" directive in /etc/nginx/nginx.conf:55
nginx: [emerg] invalid number of arguments in "proxy_read_timeout" directive in /etc/nginx/nginx.conf:55
nginx: configuration file /etc/nginx/nginx.conf test failed
Stage "Push to local registry" skipped due to earlier failure(s)
Stage "Deploy" skipped due to earlier failure(s)
Stage "Smoke test" skipped due to earlier failure(s)
Pipeline FAILED on branch feature/jenkins-red-demo
ERROR: script returned exit code 1
Finished: FAILURE
Explanation: Test and Build passed because the application is unchanged. The Config checks stage ran nginx -t in a throwaway container and failed with exit code 1, so Jenkins marked the build red, skipped Push, Deploy and Smoke test, and ran the failure post block. The registry tag list stayed the same, so a broken configuration can never be pushed or deployed.
