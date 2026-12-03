# id: kubeflow-notebook
# menu: A Kubeflow notebook will not open
# area: kubeflow
# area_label: Kubeflow
# found: 2026-01-01
# pin: true
# checks: kubeflow_notebooks, unhealthy_pods, recent_warnings, describe_pod, last_logs

## What this looks like

The notebook page does not open, or it opens and then fails. The notebook is a pod. Until that pod is running, the page has nothing to connect to.

## What we found

No local finding has been recorded yet. After this is solved, replace this paragraph with the date, the cause, and what fixed it.

## What to do

Match the notebook name to a pod in the same namespace. The pod name usually contains the notebook name.

ImagePullBackOff on that pod, in an air-gapped cluster, means the notebook image is not in the local registry, or the node does not know that registry.

Pending with a volume message means the home volume did not mount, so the notebook never started.

## When to stop

Stop when the notebook name, the pod name, and the reason are on screen.
