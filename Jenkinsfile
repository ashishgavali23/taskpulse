pipeline {
  agent any
  options {
    disableConcurrentBuilds()
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }
  environment {
    REGISTRY = '127.0.0.1:5000'
    IMAGE    = 'taskpulse'
  }

  stages {
    stage('Checkout') {
      steps {
        checkout scm
        script {
          env.GIT_SHORT = sh(script: 'git rev-parse --short HEAD', returnStdout: true).trim()
          env.IMAGE_TAG = "${env.BUILD_NUMBER}-${env.GIT_SHORT}"
        }
        echo "Building ${env.IMAGE}:${env.IMAGE_TAG} from branch ${env.BRANCH_NAME}"
      }
    }

    stage('Test') {
      steps {
        // docker cp instead of a bind mount: the host daemon cannot see Jenkins' workspace path
        sh '''
          set -e
          cid=$(docker create -w /app -e PYTHONDONTWRITEBYTECODE=1 python:3.12.8-slim-bookworm sh -c "pip install --no-cache-dir -q -r requirements-dev.txt && pytest -v -p no:cacheprovider")
          docker cp app/. "$cid":/app
          docker start -a "$cid" && rc=0 || rc=$?
          docker rm -f "$cid" > /dev/null
          exit $rc
        '''
      }
    }

    stage('Build') {
      steps {
        sh 'docker build -t "$REGISTRY/$IMAGE:$IMAGE_TAG" --build-arg APP_VERSION="$IMAGE_TAG" --build-arg GIT_COMMIT="$GIT_SHORT" .'
      }
    }

    stage('Config checks') {
      steps {
        sh '''
          set -e
          docker compose --env-file .env.example config -q
          cid=$(docker create --add-host api-a:127.0.0.1 --add-host api-b:127.0.0.1 nginx:1.27.3-alpine sh -c "apk add -q --no-cache openssl && mkdir -p /etc/nginx/certs && openssl req -x509 -nodes -newkey rsa:2048 -days 1 -keyout /etc/nginx/certs/taskpulse.key -out /etc/nginx/certs/taskpulse.crt -subj /CN=taskpulse.local && nginx -t")
          docker cp nginx/nginx.conf "$cid":/etc/nginx/nginx.conf
          docker cp nginx/upstream.d "$cid":/etc/nginx/
          docker start -a "$cid" && rc=0 || rc=$?
          docker rm -f "$cid" > /dev/null
          exit $rc
        '''
      }
    }

    stage('Push to local registry') {
      steps {
        sh 'docker push "$REGISTRY/$IMAGE:$IMAGE_TAG"'
      }
    }

    stage('Deploy') {
      when { branch 'main' }
      steps {
        withCredentials([string(credentialsId: 'taskpulse-db-password', variable: 'DB_PASSWORD')]) {
          sh 'bash scripts/deploy.sh "$IMAGE_TAG"'
        }
      }
    }

    stage('Smoke test') {
      steps {
        sh '''
          docker run --rm "$REGISTRY/$IMAGE:$IMAGE_TAG" id
          docker run --rm "$REGISTRY/$IMAGE:$IMAGE_TAG" python -c "import app; print('app imports ok')"
        '''
      }
    }

    stage('Live smoke test') {
      when { branch 'main' }
      steps {
        sh 'bash scripts/smoke.sh "$IMAGE_TAG"'
      }
    }
  }

  post {
    success { echo "Pipeline OK: ${env.IMAGE}:${env.IMAGE_TAG}" }
    failure { echo "Pipeline FAILED on branch ${env.BRANCH_NAME}" }
  }
}
