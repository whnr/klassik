# 0062. Read-ahead follows Wi-Fi or cellular

Date: 2026-11-21. Decided by Flo. Replaces the read-ahead table of [0060](0060-early-playback-and-read-ahead.md).

Status: Proposed. This text records Flo's rule after the fact. It becomes Accepted when Flo has reviewed it.

## Context

0060 prepared the rest of the current recording and only the first track of the next queue item. Low Data Mode prepared one track.
Flo wants the next work ready before it starts, but cellular data costs money. Download speed was another possible input.

## Decision

On Wi-Fi, prepare the rest of the current work or album and all of the next queue item. Never prepare the item after it.
On cellular, prepare only the next audible track, also across a work boundary. Low Data Mode and Low Power Mode use this rule.
Offline, start no transfer. Download speed never changes the set.

Wi-Fi means a path that is not cellular, not expensive and not constrained.
A change from Wi-Fi to cellular stops the speculative transfers beyond the next track at once.

## Consequences

On Wi-Fi a whole next work fills the music cache, within the limit of [0051](0051-pictures-and-album-art-in-local-storage.md).
A personal hotspot counts as cellular, because iOS reports it as an expensive path.
