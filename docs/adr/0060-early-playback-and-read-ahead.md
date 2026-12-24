# 0060. Start playback early and read ahead quietly

Date: 2026-11-18. Decided by Flo.
Replaces the complete-file requirement of [0005](0005-gapless-with-avaudioengine-and-mp3-header.md).
Extends the music cache rules of [0051](0051-pictures-and-album-art-in-local-storage.md).
Offline, its row and queue rules are replaced by [0061](0061-offline-keeps-the-whole-library-and-dims.md).

## Context

A large lossless movement took too long to start, because it had to download first. AVPlayer can stream, but its queue failed the measured MP3 join.

## Decision

Klassik decodes each track itself while its bytes arrive, and schedules the samples on one AVAudioEngine timeline. We rejected AVPlayer streaming, because gapless joins matter more than a simple engine. Klassik loads the next music ahead and shows no loading marks.

## Consequences

Klassik maintains its own transfer, buffering and decoding. A format that cannot decode early plays from its complete file. The rules and numbers are in the [design note](../early-playback.md).
