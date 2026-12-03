# id: image-or-cert
# menu: An image will not pull, or a certificate failed
# area: airgap
# area_label: Images and certificates
# found: 2026-01-01
# pin: true
# checks: image_pulls, cert_status, recent_warnings

## What this looks like

A pod stays in ImagePullBackOff or ErrImagePull, or a page fails with a certificate error. In an air-gapped cluster the image has to come from the local registry. The node has to trust that registry, and the clock has to be close enough for the certificate to be valid.

## What we found

No local finding has been recorded yet. After this is solved, replace this paragraph with the date, the cause, and what fixed it.

## What to do

Read the image name in the warning. Compare it with what the local registry actually stores. A wrong tag, and a registry the node does not know, are the usual causes.

If a certificate is expired or inside 30 days of expiry, put that date in the handoff. A clock that is wrong makes a valid certificate look expired.

## When to stop

Stop when the image name and the certificate date, or the registry error, are on screen. Leave the container runtime configuration to the cluster owner.
