#!/usr/bin/env bash
# Bring an AWS Zipline stack out of standby (see crucible-down.sh): restore
# the saved replica counts, resume scheduled jobs, and wait until the hub
# rollout is ready (its readiness probe is /ping).
#
# Usage: crucible-up.sh [cluster-name] [region]
set -euo pipefail

CLUSTER="${1:-crucible-eks}"
REGION="${2:-us-west-2}"
HUB_NAMESPACE="${HUB_NAMESPACE:-zipline-system}"
HUB_DEPLOYMENT="${HUB_DEPLOYMENT:-zipline-orchestration-hub}"
TIMEOUT_SECONDS="${TIMEOUT_SECONDS:-600}"
ANNOTATION="zipline.ai/standby-replicas"
JSONPATH_ANNOTATION="${ANNOTATION//./\\.}"

export KUBECONFIG="${KUBECONFIG:-$(mktemp)}"
aws eks update-kubeconfig --name "$CLUSTER" --region "$REGION" --kubeconfig "$KUBECONFIG" >/dev/null

for kind in statefulset deployment; do
  kubectl get "$kind" -A -o jsonpath="{range .items[*]}{.metadata.namespace} {.metadata.name} {.metadata.annotations.$JSONPATH_ANNOTATION}{\"\n\"}{end}" |
    while read -r ns name replicas; do
      [[ -z "$replicas" ]] && continue
      kubectl -n "$ns" scale "$kind" "$name" --replicas="$replicas" >/dev/null
      kubectl -n "$ns" annotate "$kind" "$name" "$ANNOTATION-" >/dev/null
      echo "scaled $kind $ns/$name to $replicas"
    done
done

resume() {
  kubectl get "$1" -A -o jsonpath="{range .items[*]}{.metadata.namespace} {.metadata.name} {.metadata.annotations.$JSONPATH_ANNOTATION}{\"\n\"}{end}" |
    while read -r ns name mark; do
      [[ "$mark" == "resume" ]] || continue
      kubectl -n "$ns" patch "$1" "$name" --type merge -p '{"spec":{"suspend":false}}' >/dev/null
      kubectl -n "$ns" annotate "$1" "$name" "$ANNOTATION-" >/dev/null
      echo "resumed $1 $ns/$name"
    done
}
resume cronjob
if kubectl api-resources -o name | grep -qx 'scheduledsparkapplications.sparkoperator.k8s.io'; then
  resume scheduledsparkapplication
fi

echo "waiting for the hub..."
if ! kubectl -n "$HUB_NAMESPACE" rollout status "deployment/$HUB_DEPLOYMENT" --timeout="${TIMEOUT_SECONDS}s"; then
  kubectl -n "$HUB_NAMESPACE" get pods -o wide >&2
  exit 1
fi
echo "hub ready after ${SECONDS}s"
