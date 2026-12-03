# id: rancher-ui
# menu: The Rancher page will not open
# area: rancher
# area_label: Rancher
# found: 2026-01-01
# pin: true
# checks: rancher_status, listen_ports, recent_warnings

## What this looks like

The Rancher address does not load, or it loads and then errors. Rancher's own pods run in the cattle-system namespace. The page can fail while the rest of the cluster is fine.

## What we found

No local finding has been recorded yet. After this is solved, replace this paragraph with the date, the cause, and what fixed it.

## What to do

See whether the Rancher pods are running. A pod that is not running is the first fact to hand over.

Then see whether this machine is listening on 443 or 80. The list is only the machine you are logged into. A control-plane node and a jump host look different.

Warning events from cattle-system name the part that failed: a webhook, a certificate, or a leader election.

## When to stop

Stop when the Rancher pod status and any warning from its namespace are on screen.
