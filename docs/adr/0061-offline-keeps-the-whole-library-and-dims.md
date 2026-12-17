# 0061. Offline keeps the whole library and dims what cannot play

Date: 2026-12-16. Accepted.
Replaces, while Klassik is offline, the no-mark rule for rows and the pause at an unavailable next track of [0060](0060-early-playback-and-read-ahead.md).

## Context

Other players switch to an offline mode that shows only downloads. Klassik is as much a library as a player.

## Decision

Offline, the whole library stays. A row dims at the highest level with nothing on this iPhone inside it. The queue skips what is not on this iPhone.

## Consequences

Each person, work, album and recording must know whether anything inside it is on this iPhone.
