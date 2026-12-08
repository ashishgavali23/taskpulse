FROM jenkins/jenkins:2.541.3-lts-jdk17
# Docker CLI + Compose plugin, copied from the official image (the stock Jenkins image has no docker command)
COPY --from=docker:27.5.1-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker:27.5.1-cli /usr/local/libexec/docker/cli-plugins/docker-compose /usr/local/libexec/docker/cli-plugins/docker-compose
