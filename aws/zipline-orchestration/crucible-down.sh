#!/usr/bin/env bash
# Put an AWS Zipline stack into standby: scale every workload that runs on
# Karpenter capacity to 0 so Karpenter removes those nodes. The EKS control
# plane, the managed node group (Karpenter and the AWS controllers), RDS,
# DynamoDB and S3 stay, so crucible-up.sh brings the stack back in minutes.
#
# Usage: crucible-down.sh [cluster-name] [region]
# Replica counts are saved in the zipline.ai/standby-replicas annotation.
# A later `tofu apply` that re-renders a helm release resets its replicas.
set -euo pipefail

CLUSTER="${1:-crucible-eks}"
REGION="${2:-us-west-2}"
# Namespaces whose pods run on the managed node group and must keep running.
KEEP_NAMESPACES="${KEEP_NAMESPACES:-kube-system}"
ANNOTATION="zipline.ai/standby-replicas"

export KUBECONFIG="${KUBECONFIG:-$(mktemp)}"
aws eks update-kubeconfig --name "$CLUSTER" --region "$REGION" --kubeconfig "$KUBECONFIG" >/dev/null

keep() { [[ " $KEEP_NAMESPACES " == *" $1 "* ]]; }

for kind in deployment statefulset; do
  kubectl get "$kind" -A -o jsonpath='{range .items[*]}{.metadata.namespace} {.metadata.name} {.spec.replicas}{"\n"}{end}' |
    while read -r ns name replicas; do
      keep "$ns" && continue
      [[ "$replicas" == "0" ]] && continue
      kubectl -n "$ns" annotate "$kind" "$name" --overwrite "$ANNOTATION=$replicas" >/dev/null
      kubectl -n "$ns" scale "$kind" "$name" --replicas=0 >/dev/null
      echo "scaled $kind $ns/$name from $replicas to 0"
    done
done

# Scheduled jobs would start Karpenter nodes during standby.
kubectl get cronjob -A -o jsonpath='{range .items[*]}{.metadata.namespace} {.metadata.name} {.spec.suspend}{"\n"}{end}' |
  while read -r ns name suspended; do
    keep "$ns" && continue
    [[ "$suspended" == "true" ]] && continue
    kubectl -n "$ns" annotate cronjob "$name" --overwrite "$ANNOTATION=resume" >/dev/null
    kubectl -n "$ns" patch cronjob "$name" --type merge -p '{"spec":{"suspend":true}}' >/dev/null
    echo "suspended cronjob $ns/$name"
  done
if kubectl api-resources -o name | grep -qx 'scheduledsparkapplications.sparkoperator.k8s.io'; then
  kubectl get scheduledsparkapplication -A -o jsonpath='{range .items[*]}{.metadata.namespace} {.metadata.name} {.spec.suspend}{"\n"}{end}' |
    while read -r ns name suspended; do
      [[ "$suspended" == "true" ]] && continue
      kubectl -n "$ns" annotate scheduledsparkapplication "$name" --overwrite "$ANNOTATION=resume" >/dev/null
      kubectl -n "$ns" patch scheduledsparkapplication "$name" --type merge -p '{"spec":{"suspend":true}}' >/dev/null
      echo "suspended scheduledsparkapplication $ns/$name"
    done
fi

echo "waiting for Karpenter to remove its nodes..."
deadline=$((SECONDS + 900))
while (( SECONDS < deadline )); do
  left=$(kubectl get nodeclaims.karpenter.sh --no-headers 2>/dev/null | wc -l)
  (( left == 0 )) && { echo "standby: no Karpenter nodes left after ${SECONDS}s"; exit 0; }
  sleep 15
done
echo "Karpenter nodes still present after 15 minutes:" >&2
kubectl get nodeclaims.karpenter.sh >&2
kubectl get pods -A --field-selector=status.phase=Running -o wide | grep -v -E "^($(tr ' ' '|' <<<"$KEEP_NAMESPACES")) " >&2 || true
exit 1
