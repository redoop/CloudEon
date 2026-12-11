pipeline {
  agent any

  options {
    timestamps()
    timeout(time: 3, unit: 'HOURS')
    buildDiscarder(logRotator(numToKeepStr: '30'))
  }

  parameters {
    string(name: 'VERSION', defaultValue: 'v2.0.0-beta.2', description: '版本号（同时作为镜像 tag 与 Nexus 版本）')
    string(name: 'GIT_BRANCH', defaultValue: 'dev2.0', description: 'CloudEon 分支')
    booleanParam(name: 'DEPLOY', defaultValue: true, description: 'S5/S6 部署到宿主机 7700 端口')
    booleanParam(name: 'PUBLISH_NEXUS', defaultValue: true, description: 'S8 产物发布到 Nexus')
  }

  environment {
    CI_DIR = '/opt/ci-cache/cloudeon/ci'
  }

  stages {
    stage('S1 取源码') {
      steps { sh '"$CI_DIR/01-sync-source.sh"' }
    }
    stage('S2 配置归一') {
      steps { sh '"$CI_DIR/02-patch-config.sh"' }
    }
    stage('S3 编译') {
      steps { sh '"$CI_DIR/03-build.sh"' }
    }
    stage('S4 打包镜像') {
      steps {
        withCredentials([usernamePassword(credentialsId: 'nexus-ambari-env', usernameVariable: 'NEXUS_USER', passwordVariable: 'NEXUS_PASS')]) {
          sh '"$CI_DIR/04-image.sh"'
        }
      }
    }
    stage('S5/S6 部署') {
      when { expression { params.DEPLOY } }
      steps { sh '"$CI_DIR/05-deploy.sh"' }
    }
    stage('S7 冒烟验证') {
      when { expression { params.DEPLOY } }
      steps { sh '"$CI_DIR/06-verify.sh"' }
    }
    stage('S8 发布 Nexus') {
      when { expression { params.PUBLISH_NEXUS } }
      steps {
        withCredentials([usernamePassword(credentialsId: 'nexus-ambari-env', usernameVariable: 'NEXUS_USER', passwordVariable: 'NEXUS_PASS')]) {
          sh '"$CI_DIR/07-publish-nexus.sh"'
        }
      }
    }
  }

  post {
    success {
      script {
        def commit = sh(returnStdout: true, script: 'cat /opt/ci-cache/cloudeon/ci/.last-commit 2>/dev/null || echo unknown').trim()
        def fp = sh(returnStdout: true, script: 'cat /opt/ci-cache/cloudeon/ci/.last-fingerprint 2>/dev/null || echo unknown').trim()
        def info = '{\n  "project": "CloudEon",\n  "version": "' + params.VERSION + '",\n  "buildNumber": "' + env.BUILD_NUMBER + '",\n  "commit": "' + commit + '",\n  "fingerprint": "' + fp + '",\n  "image": "cloudeon:' + params.VERSION + '",\n  "registryImage": "192.168.100.103:8083/cloudeon:' + params.VERSION + '-b' + env.BUILD_NUMBER + '",\n  "deployed": ' + params.DEPLOY + ',\n  "buildUrl": "' + env.BUILD_URL + '"\n}'
        writeFile file: 'build-info.json', text: info
        archiveArtifacts artifacts: 'build-info.json', fingerprint: true
        echo 'CloudEon ' + params.VERSION + ' 编译部署完成 -> http://192.168.100.103:7700 （commit ' + commit + '，指纹 ' + fp + '）'
      }
    }
    failure {
      sh 'docker logs --tail 120 cloudeon 2>&1 || true'
    }
  }
}
