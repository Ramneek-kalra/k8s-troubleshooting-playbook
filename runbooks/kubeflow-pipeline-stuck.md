# id: kubeflow-pipeline-stuck
# menu: A Kubeflow pipeline stays on one step
# area: kubeflow
# area_label: Kubeflow
# found: 2026-01-01
# pin: true
# checks: kubeflow_pipelines, unhealthy_pods, recent_warnings, describe_pod, last_logs

## What this looks like

A pipeline run does not finish. The screen stays on one step, or the run is marked Failed or Error. The step has a pod. That pod may be Pending, still starting, or in CrashLoopBackOff.

## What we found

No local finding has been recorded yet. After this is solved, replace this paragraph with the date, the cause, and what fixed it.

## What to do

Find the workflow whose phase is Failed, Error, or Pending. The step that stopped has a pod in the same namespace. Enter that namespace and pod name when the guide asks.

Pending usually means the step has not been placed on a machine yet: the image, the volume, or the machine capacity.

Failed or Error means the step ran and returned a failure. The log is the step's own output.

If no pipeline runs are listed, Kubeflow Pipelines is missing or this login cannot read it. Say that in the handoff.

## When to stop

Stop when the workflow name, the pod name, and the last warning or log line are on screen.
