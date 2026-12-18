# Deploy step of the CI/CD pipeline (Viktor).
#
# CI pushes ghcr.io/<owner>/livepoll-<service>:<commit> for every merge to main.
# "make deploy" rolls that commit out to the local k3d cluster with Helm:
#
#   git checkout main && git pull
#   make deploy                 # deploys the commit you are on (HEAD)
#   make deploy TAG=<commit>    # or any commit CI has built
#   make rollback               # back to the previous Helm revision
#
# Needs: the k3d cluster and the livepoll-db Secret from k8s/README.md, and the 3
# ghcr.io packages set to Public (otherwise the cluster can't pull them).

OWNER     ?= andrejd6082
REGISTRY  ?= ghcr.io/$(OWNER)
TAG       ?= $(shell git rev-parse HEAD)
RELEASE   ?= livepoll
NAMESPACE ?= livepoll
SERVICES  := vote result worker
# Minutes to wait for CI to publish the images before giving up.
WAIT_MIN  ?= 20

.PHONY: help deploy wait-images rollback status history

help:
	@echo "make deploy [TAG=<commit>]   wait for CI's images, then helm upgrade to them"
	@echo "make rollback                previous Helm revision"
	@echo "make status                  pods, images and the Helm release"
	@echo "make history                 Helm revisions"

# Waits until CI has pushed all 3 images for TAG (so "make deploy" can be run right
# after merging). SKIP_WAIT=1 skips this, e.g. for images imported with k3d.
wait-images:
ifndef SKIP_WAIT
	@for s in $(SERVICES); do \
	  img=$(REGISTRY)/livepoll-$$s:$(TAG); \
	  printf "waiting for %s " "$$img"; \
	  n=0; \
	  until docker buildx imagetools inspect "$$img" >/dev/null 2>&1; do \
	    n=$$((n+1)); \
	    if [ $$n -gt $$(( $(WAIT_MIN) * 6 )) ]; then \
	      echo; echo "Not found after $(WAIT_MIN) min. Did CI pass on main for this commit? Is the package Public?"; \
	      exit 1; \
	    fi; \
	    printf "."; sleep 10; \
	  done; \
	  echo " found"; \
	done
endif

# Helm only applies the change (no --wait / --rollback-on-failure): the chart's backup
# PVC stays Pending until the first backup Job runs (local-path binds on first use), so
# waiting for "all resources ready" would hang. We wait for the 3 app Deployments instead.
deploy: wait-images
	@set -e; start=$$(date +%s); \
	helm upgrade --install $(RELEASE) ./helm/livepoll -n $(NAMESPACE) \
	  --reset-then-reuse-values \
	  --set vote.image.repository=$(REGISTRY)/livepoll-vote     --set vote.image.tag=$(TAG) \
	  --set result.image.repository=$(REGISTRY)/livepoll-result --set result.image.tag=$(TAG) \
	  --set worker.image.repository=$(REGISTRY)/livepoll-worker --set worker.image.tag=$(TAG) \
	  --timeout 5m; \
	for d in $(SERVICES); do \
	  kubectl rollout status deploy/$$d -n $(NAMESPACE) --timeout=3m || \
	    { echo "Rollout of $$d failed. Undo it with: make rollback"; exit 1; }; \
	done; \
	end=$$(date +%s); \
	echo "Deployed $(TAG) in $$((end-start)) s"; \
	if committed=$$(git log -1 --format=%ct $(TAG) 2>/dev/null); then \
	  echo "Commit to live: $$((end-committed)) s (from the commit/merge time of $(TAG))"; \
	fi

rollback:
	helm rollback $(RELEASE) -n $(NAMESPACE)
	kubectl rollout status deploy/vote -n $(NAMESPACE)

status:
	@kubectl get pods -n $(NAMESPACE) -o wide
	@echo
	@kubectl get deploy -n $(NAMESPACE) -o custom-columns='NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image,READY:.status.readyReplicas'
	@echo
	@helm list -n $(NAMESPACE)

history:
	helm history $(RELEASE) -n $(NAMESPACE)
