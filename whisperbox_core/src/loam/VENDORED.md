# Vendored: Loam's delivery wire

From github.com/vpavlin/loam-basecamp, commit efaeaec (branch feat/delivery-transport-header),
`core/include/loam/`. Previously 87b2acd (loam_core 0.7.4); efaeaec changes only delivery_transport.hpp:
the peerless watchdog also re-dials a node that never had peers (2x peerlessSeconds; a node started
offline never re-dials on delivery < v0.40, and an Edge node has no connectivity loop), and waits 3x on
an ADOPTED node so two modules on one node don't take turns restarting it.

- delivery_transport.hpp (LOAM_DELIVERY_WIRE_VERSION 1)
- segment_compat.hpp

Used by whisperbox_core's direct transport (ADR 0021): delivery_module without loam_core, on the same
wire as loam_core and the Loam phones. Don't edit here: change it upstream (with the shared vectors in
core/test/delivery_vectors.json), then copy both files again and update this commit.

**Local change (whisperbox_core 1.2.0, 2026-12-01):** the logos.test `entryNodes` replaced by the 12 addresses after the fleet key rotation of 2026-11-27 (same as morpheus_bridge_core 0.2.0). Port upstream.

**Local change (2026-12-03, for the release after 1.3.0):** the fix from loam-basecamp b46fdc3 (branch fix/restart-after-stop), only
that commit's changes: delivery_module 0.4 answers stop() before the node has stopped and refuses a start until then, so the transport
tries again every 2 s for up to 3 min; entry nodes with the fleet's retired keys are ignored.
Don't copy the whole upstream header: it also has `rln = true` as the default (WhisperBox passes false in its own call), 6 entry nodes
instead of 12, and 90 s instead of 30 s before starting an adopted node.
