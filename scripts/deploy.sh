#!/usr/bin/env bash
# ============================================================
# EKS Microservices — Deployment & Operations Runbook
# ============================================================
# Usage:
#   ./scripts/deploy.sh [command]
#
# Commands:
#   deploy        Deploy all manifests (v1)
#   status        Check pod, service, and ingress status
#   logs-ums      Tail User Management logs
#   logs-notify   Tail Notification Service logs
#   rollout-v2    Roll notification service to v2 (set-image)
#   rollback      Roll back notification service to previous version
#   health        Hit health endpoints via cluster DNS
#   teardown      Delete all deployed resources
# ============================================================

set -euo pipefail

NAMESPACE="default"
DOMAIN="${DOMAIN:-services.yourdomain.com}"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

check_prereqs() {
  command -v kubectl &>/dev/null || error "kubectl not found"
  kubectl cluster-info &>/dev/null || error "Cannot reach cluster. Is kubeconfig set?"
}

cmd_deploy() {
  info "Deploying microservices stack (v1)..."
  info "Verifying ALB Ingress Controller is running..."
  kubectl get pods -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller \
    | grep Running || warn "ALB Ingress Controller not found — ingress may not work"

  info "Verifying External DNS is running..."
  kubectl get pods -n kube-system -l app=external-dns \
    | grep Running || warn "External DNS not found — Route53 records won't auto-create"

  info "Applying manifests..."
  kubectl apply -f kube-manifests/v1/

  info "Waiting for deployments to be ready..."
  kubectl rollout status deployment/usermgmt-microservice -n $NAMESPACE --timeout=300s
  kubectl rollout status deployment/notification-microservice -n $NAMESPACE --timeout=300s

  info "Deployment complete."
  cmd_status
}

cmd_status() {
  echo ""
  info "=== Pods ==="
  kubectl get pods -n $NAMESPACE -l "app in (usermgmt-restapp, notification-restapp)" -o wide

  echo ""
  info "=== Services ==="
  kubectl get svc -n $NAMESPACE

  echo ""
  info "=== Ingress ==="
  kubectl get ingress -n $NAMESPACE
  echo ""
}

cmd_logs_ums() {
  info "Tailing User Management logs (Ctrl+C to stop)..."
  kubectl logs -f -n $NAMESPACE \
    -l app=usermgmt-restapp \
    --tail=50
}

cmd_logs_notify() {
  info "Tailing Notification Service logs (Ctrl+C to stop)..."
  kubectl logs -f -n $NAMESPACE \
    -l app=notification-restapp \
    --tail=50
}

# ── Rollout Strategy 01: Imperative set-image ─────────────────────────────────
cmd_rollout_v2() {
  info "Strategy 01 — Rolling out Notification Service v2 via set-image..."
  kubectl set image deployment/notification-microservice \
    notification-service=stacksimplify/kube-notifications-microservice:2.0.0 \
    -n $NAMESPACE

  info "Watching rollout status..."
  kubectl rollout status deployment/notification-microservice -n $NAMESPACE

  info "ReplicaSets after rollout:"
  kubectl get rs -n $NAMESPACE -l app=notification-restapp

  info "Rollout history:"
  kubectl rollout history deployment/notification-microservice -n $NAMESPACE
}

# ── Rollback ──────────────────────────────────────────────────────────────────
cmd_rollback() {
  warn "Rolling back Notification Service to previous revision..."
  kubectl rollout undo deployment/notification-microservice -n $NAMESPACE

  info "Watching rollback status..."
  kubectl rollout status deployment/notification-microservice -n $NAMESPACE

  info "Current image after rollback:"
  kubectl get deployment/notification-microservice -n $NAMESPACE \
    -o jsonpath='{.spec.template.spec.containers[0].image}'
  echo ""
}

cmd_health() {
  info "Checking health endpoints..."
  echo ""
  echo "User Management:    https://${DOMAIN}/usermgmt/health-status"
  echo "Notification (UMS): https://${DOMAIN}/usermgmt/notification-health-status"
  echo "Notification info:  https://${DOMAIN}/usermgmt/notification-service-info"
  echo ""
  if command -v curl &>/dev/null; then
    info "Hitting User Management health endpoint..."
    curl -sf "https://${DOMAIN}/usermgmt/health-status" && echo "" || warn "Health check failed — is the ALB ready?"
  fi
}

cmd_teardown() {
  warn "This will delete all deployed resources. Press Ctrl+C to cancel (5s)..."
  sleep 5
  info "Deleting resources..."
  kubectl delete -f kube-manifests/v1/ --ignore-not-found
  info "Teardown complete."
}

# ── Entrypoint ────────────────────────────────────────────────────────────────
check_prereqs

case "${1:-help}" in
  deploy)      cmd_deploy ;;
  status)      cmd_status ;;
  logs-ums)    cmd_logs_ums ;;
  logs-notify) cmd_logs_notify ;;
  rollout-v2)  cmd_rollout_v2 ;;
  rollback)    cmd_rollback ;;
  health)      cmd_health ;;
  teardown)    cmd_teardown ;;
  *)
    echo "Usage: $0 {deploy|status|logs-ums|logs-notify|rollout-v2|rollback|health|teardown}"
    exit 1
    ;;
esac
