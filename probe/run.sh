#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
mkdir -p probe/package/{Klassik,KlassikEngine,Tests}
for name in BestKnown FLACArtwork PositionScrub SectionFolds PlaybackState Catalogue JSONValue Person; do
  cp "Klassik/$name.swift" probe/package/Klassik/
done
for name in AudioStorageBudget AudioTimeline FadeOptions GaplessGate ITunesSMPB M4AGaplessInfo MP3GaplessInfo PaddingDetector PartialAudioFile PlaybackNotifications; do
  cp "KlassikEngine/$name.swift" probe/package/KlassikEngine/
done
for name in BestKnown FLACArtwork PositionScrub SectionFolds PlaybackState AudioStorageBudget AudioTimeline GaplessGate ITunesSMPB PaddingDetector PartialAudioFile; do
  cp "KlassikTests/${name}Tests.swift" probe/package/Tests/
done
cp probe/Package.swift probe/package/Package.swift
cd probe/package
swift --version
time -p swift test --jobs 2
time -p swift test --jobs 2
