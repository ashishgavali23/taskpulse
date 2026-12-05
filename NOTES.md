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
