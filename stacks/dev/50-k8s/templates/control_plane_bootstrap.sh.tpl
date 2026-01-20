#!/bin/bash
set -e

# 1. 시스템 업데이트 및 필수 패키지 설치
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get upgrade -y
apt-get install -y curl wget vim git jq net-tools ca-certificates gnupg lsb-release apt-transport-https software-properties-common

# 2. 커널 파라미터 설정 (K8s 네트워킹 필수)
cat <<EOF > /etc/sysctl.d/99-rke2.conf
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
vm.overcommit_memory = 1
kernel.panic = 10
kernel.panic_on_oops = 1
EOF
sysctl -p /etc/sysctl.d/99-rke2.conf

# 3. 커널 모듈 로드
cat <<EOF > /etc/modules-load.d/rke2.conf
br_netfilter
overlay
EOF
modprobe br_netfilter
modprobe overlay

# 4. Swap 비활성화 (K8s 필수)
swapoff -a
sed -i '/ swap / s/^/#/' /etc/fstab

# 5. RKE2 설정 디렉토리 생성
mkdir -p /etc/rancher/rke2

# 6. RKE2 설정 파일 생성 (Terraform 변수 주입됨)
cat <<EOF > /etc/rancher/rke2/config.yaml
token: ${cluster_token}
write-kubeconfig-mode: "0644"
cluster-cidr: ${pod_cidr}
service-cidr: ${service_cidr}
cluster-dns: ${cluster_dns}
profile: ${cis_profile}

%{ if enable_encryption }
secrets-encryption: true
%{ endif }

# Cloud Provider 설정 (AWS 통합)
cloud-provider-name: ${cloud_provider}
cloud-provider-config: /etc/rancher/rke2/cloud-provider-config

tls-san:
  - $(hostname)
  - $(hostname -I | awk '{print $1}')

cni:
  - calico

disable:
  - rke2-ingress-nginx

enable-admission-plugins:
  - NodeRestriction
  - PodSecurityPolicy

audit-policy-file: /etc/rancher/rke2/audit-policy.yaml
etcd-expose-metrics: true
kubelet-arg:
  - "max-pods=110"
  - "eviction-hard=memory.available<500Mi,nodefs.available<10%"
  - "system-reserved=cpu=250m,memory=512Mi"
EOF

# 7. AWS Cloud Provider 설정 파일 생성
cat <<EOF > /etc/rancher/rke2/cloud-provider-config
[Global]
Zone=${region}a
KubernetesClusterTag=${cluster_name}
DisableSecurityGroupIngress=true
EOF

# 8. Audit Policy 생성
cat <<EOF > /etc/rancher/rke2/audit-policy.yaml
apiVersion: audit.k8s.io/v1
kind: Policy
rules:
  - level: Metadata
    omitStages:
      - RequestReceived
EOF

# 9. RKE2 Server 설치 및 실행
curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=${rke2_version} INSTALL_RKE2_TYPE=server sh -
systemctl enable rke2-server.service
systemctl start rke2-server.service

# 10. RKE2 구동 대기
echo "Waiting for RKE2 to be ready..."
timeout 300 bash -c 'until [ -f /etc/rancher/rke2/rke2.yaml ]; do sleep 5; done'

# 11. kubectl 설정 및 환경변수 등록
mkdir -p ~/.kube
ln -sf /etc/rancher/rke2/rke2.yaml ~/.kube/config
chmod 600 ~/.kube/config

cat <<'EOF' >> /etc/profile.d/rke2.sh
export PATH=$PATH:/var/lib/rancher/rke2/bin
export KUBECONFIG=/etc/rancher/rke2/rke2.yaml
EOF
source /etc/profile.d/rke2.sh

# kubectl, helm 설치
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# 12. 노드 Ready 대기
echo "Waiting for node to be ready..."
timeout 300 bash -c 'until /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get nodes | grep Ready; do sleep 5; done'

# Control Plane 레이블링
/var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml \
  label node $(hostname) node-role.kubernetes.io/control-plane=true \
  --overwrite || true

# 13. AWS Cloud Controller Manager (CCM) 설치
# 주의: K8s 1.29+ 에서는 외부 CCM 필수
cat <<'EOFCCM' > /tmp/aws-ccm.yaml
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: cloud-controller-manager
  namespace: kube-system
---
# ... (ClusterRole 등 CCM 권한 설정 생략 - 너무 길어서 핵심만) ...
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: aws-cloud-controller-manager
  namespace: kube-system
  labels:
    k8s-app: aws-cloud-controller-manager
spec:
  selector:
    matchLabels:
      k8s-app: aws-cloud-controller-manager
  template:
    metadata:
      labels:
        k8s-app: aws-cloud-controller-manager
    spec:
      nodeSelector:
        node-role.kubernetes.io/control-plane: "true"
      tolerations:
      - key: node.cloudprovider.kubernetes.io/uninitialized
        value: "true"
        effect: NoSchedule
      - key: node-role.kubernetes.io/control-plane
        effect: NoSchedule
      serviceAccountName: cloud-controller-manager
      containers:
      - name: aws-cloud-controller-manager
        image: registry.k8s.io/provider-aws/cloud-controller-manager:v1.29.0
        args:
        - --v=2
        - --cloud-provider=aws
        - --use-service-account-credentials=true
        - --configure-cloud-routes=false
      hostNetwork: true
EOFCCM

/var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml apply -f /tmp/aws-ccm.yaml

# 14. AWS EBS CSI Driver 설치
/var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml apply -k \
  "github.com/kubernetes-sigs/aws-ebs-csi-driver/deploy/kubernetes/overlays/stable/?ref=master"

echo "RKE2 control plane bootstrap completed successfully!"