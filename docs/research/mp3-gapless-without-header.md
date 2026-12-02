# MP3 transitions without a gapless header

## Recommendation for Flo

Keep automatic playback unchanged until an iPhone Lab experiment validates a bounded silence trim.
Test that trim as an optional repair for adjacent movements within one recording.
Prefer valid gapless metadata, including MP3 `iTunSMPB`, before any guess.
Do not apply a universal 1,105-sample cut or an automatic crossfade.

The trade-off: a bounded trim can shorten artificial gaps, but it can also remove quiet music or intended silence.
No signal-only method can distinguish those cases reliably.
This note proposes research, not an accepted design decision or an app change.

## What Klassik does

`KlassikEngine/StreamDecoder.swift` wraps Apple's AudioFile API with ExtAudioFile and reads decoded PCM.
The complete-file path uses AVAudioFile in `KlassikEngine/GaplessEngine.swift`.
Both paths use `MP3GaplessInfo` when the Xing/Info frame supplies delay and padding.
Without that data, both paths play all returned frames.
The MP3 parser does not read ID3 `iTunSMPB`; the M4A parser reads that tag inside its container.

[ADR 0005](../adr/0005-gapless-with-avaudioengine-and-mp3-header.md) records an iOS 26 measurement: Apple's decoder removed its own 529-sample delay.
That measurement left encoder delay for Klassik to remove.
Current code also handles files whose system decoder already removes the declared delay and padding.
Neither observation proves the behavior of every headerless file on iOS 27.
Apple publishes priming controls, but its documentation does not promise a fixed MP3 delay for these file APIs.
See [AudioConverterPrimeInfo](https://developer.apple.com/documentation/audiotoolbox/audioconverterprimeinfo).
Do not confuse sample-rate converter priming with additional MP3 samples to cut.

## Which counts can be known

[LAME's technical FAQ](https://lame.sourceforge.io/tech-FAQ.txt) explains encoder delay, decoder delay, overlap and final frame padding.
Its historical decoder statements describe the tested decoders, not a universal Apple contract.

[LAME encoder.h](https://github.com/lameproject/lame/blob/master/libmp3lame/encoder.h) defines encoder delay as 576 samples.
It defines decoder delay as 528 and explains the extra sample in the combined alignment.
Thus the common raw-decoder alignment is `576 + 528 + 1 = 1,105` samples.
At 44.1 kHz, those components last 13.061 ms, 11.995 ms, and 25.057 ms respectively.
At 48 kHz, 1,105 samples last 23.021 ms.
If Apple already removes 529, cutting 1,105 again removes 529 samples of wanted audio.
Other encoders need other delays; LAME's own decode option accepts a different encoder delay.
See [LAME decoding documentation](https://github.com/lameproject/lame/blob/master/doc/html/detailed.html#decode-mp3delay).

There is no constant final padding equal to the encoder delay.
[LAME's flush implementation](https://github.com/lameproject/lame/blob/master/libmp3lame/lame.c) rounds the final sample count to complete frames.
It computes `end_padding = samples_per_frame - (samples_to_encode % samples_per_frame)`.
It adds another frame when that result is below 576.
For MPEG-1, this gives 576–1,727 encoded padding samples, depending on the input remainder.
Those encoded counts exclude decoder delay; they are not directly the decoded trailing silence length.
`POSTDELAY = 1152` is an internal buffering constant, not a universal trailing cut.
A 1,152-sample MPEG-1 frame lasts 26.122 ms at 44.1 kHz.
The frame header's byte-padding bit controls bitrate alignment; it does not disclose the original PCM endpoint.

### Xing/Info and LAME extension

[LAME VbrTag.c](https://github.com/lameproject/lame/blob/master/libmp3lame/VbrTag.c) defines and reads this format.
Xing/Info identifies a metadata frame, with flags for frame count, byte count, seek table and quality.
The LAME extension packs encoder delay and padding into two 12-bit fields across three bytes.
With frame count `F`, samples per frame `S`, delay `D`, and padding `P`, original length is `F*S-D-P`.
Xing alone does not guarantee valid trim counts; validate the extension and count consistency.
For MPEG-1 Layer III, `S=1152`; MPEG-2 uses 576.

### iTunSMPB in MP3

Absence of Xing does not prove absence of gapless metadata.
An ID3 comment can carry `iTunSMPB`; remuxers can also expose it through TXXX.
Its hexadecimal text starts with a reserved field, encoder priming, remainder, and original sample count.
The common widths are eight, eight, eight, and sixteen hexadecimal digits.
For example, priming `00000240` means 576 samples, not 240 decimal samples.
Treat these as encoder-domain counts and validate them against decoded behavior before trimming.
Reject inconsistent counts and prevent a second trim when Apple already applies them.

[FFmpeg's MP3 demuxer](https://github.com/FFmpeg/FFmpeg/blob/master/libavformat/mp3dec.c) implements both metadata paths.
It gives LAME data priority, checks iTunSMPB count consistency, and adds its own decoder delay separately.
This is implementation evidence, not an Apple specification of the private tag.
Klassik would need equivalent handling in both decoding paths, with seek and duration tests.

## Measurements and limits

Research date: 2026-11-28. No app code changed.
I searched this worktree and `/home/sz-codex` for WAV, MP3, CAF and capture files.
I also read all available comments on release PR #268, including Flo's comment through its API author field.
I found no Playback Lab output WAV or matching sidecar there.
I did not read `/home/agents` or measure Flo's music.
Therefore, this note contains no measurements of an installed Lab capture.

The Lab's `mp3-no-header` case uses libmp3lame, 320 kbit/s, 44.1 kHz and `-write_xing 0`.
I used those settings for a synthetic Linux probe with FFmpeg 6.1.1 and its native MP3 decoder.
Input: mono 16-bit PCM, 44.1 kHz, 440 Hz sine, amplitude 8,192, starting at phase zero.
Each input had exactly the sample count shown below.
Delay minimizes squared error against input samples 2,000–5,999, over candidate offsets 1,000–1,199.
These results test the algorithm assumptions; they do not measure Apple's decoder.

| Input samples | Decoded samples | Measured delay | Excess samples | Tail after aligned input |
|---:|---:|---:|---:|---:|
| 441,000 | 442,368 | 1,105 | 1,368 | 263 |
| 441,001 | 442,368 | 1,105 | 1,367 | 262 |
| 441,100 | 442,368 | 1,105 | 1,268 | 163 |

The first case adds 31.020 ms overall.
A fixed 1,105-sample leading cut leaves 263 extra samples, or 5.964 ms.
The other cases leave different tails despite identical encoder settings.
This disproves a single leading-delay cut as a complete repair.

### Silence detection

I removed samples before the first, and after the last, absolute amplitude above the stated threshold.
This deliberately simple detector shows sensitivity; it is not a proposed production detector.

| Input samples | Threshold | Leading cut | Trailing cut | Retained length minus original |
|---:|---:|---:|---:|---:|
| 441,000 | −60 dBFS | 1,106 | 263 | −1 |
| 441,001 | −60 dBFS | 1,106 | 263 | −2 |
| 441,100 | −60 dBFS | 1,106 | 163 | −1 |
| 441,000 | −80 dBFS | 1,098 | 245 | +25 |
| 441,001 | −80 dBFS | 1,098 | 245 | +24 |
| 441,100 | −80 dBFS | 1,098 | 136 | +34 |

Near-correct duration does not prove correct audio: the first source sample is itself zero.
Codec ringing also crosses the threshold before and after the wanted signal.
Noise floors, reverberation, slow attacks and deliberate pauses make real recordings harder.

For a Lab experiment, inspect at most 50 ms at each decoded edge, across every channel.
Require sustained low window energy, rather than a single zero crossing.
Try 1 ms windows, −60/−80 dBFS thresholds, and a 1 ms guard of retained audio.
These are proposed experiment settings, not measured safe limits.
If evidence is ambiguous, retain the edge.
Hold the decoded tail and preload the next head before scheduling their boundary.
Never classify missing network bytes as silence.

### Short crossfade

I repeated each trimmed signal and overlapped 441 samples with complementary linear ramps: 10 ms at 44.1 kHz.
For the 441,000-sample case at −60 dBFS, the hard join step measured 0.030649 full scale.
The larger crossfade entry/exit step measured 0.012977 full scale.
At −80 dBFS, those values were 0.000024 and 0.007095: this metric became worse.
The metric covers splice edges, not perceived quality or the largest sample change inside the overlap.
Repeating a tone is not a real movement transition; I made no listening-quality claim.

A 10 ms overlap shortens the timeline by 441 samples and blends different musical instants.
Applied without trimming, it cannot remove the first probe's 31.020 ms excess duration; 21.020 ms remains.
A fade can mask clicks but cannot recover an unknown endpoint.
Correlated signals can cancel; equal-power ramps can increase the level of matching signals.
Do not reuse skip/seek fades as proof of natural-transition behavior.

### Reproduction

Generate the sine with `round(8192*sin(2*pi*440*i/44100))`, for `i=0..N-1`, as signed 16-bit PCM.
Encode and decode with these commands, substituting the generated WAV:

```sh
ffmpeg -v error -i input.wav -c:a libmp3lame -b:a 320k -ar 44100 -write_xing 0 output.mp3
ffmpeg -v error -i output.mp3 -f f32le -acodec pcm_f32le output.f32
```

Count floats, align by the stated squared-error search, and count edge samples below each threshold.
For crossfade index `i=0..440`, use `tail[i]*(1-i/440)+head[i]*(i/440)`.
Compare its entry and exit against their neighboring retained samples.
No generated audio belongs in the public repository.

## Required iPhone evidence before implementation

Capture unchanged, guessed-delay, bounded-trim and trim-plus-crossfade variants in the Playback Lab.
Use the same continuous source for headered and headerless encodings, plus lossless reference output.
Include the generated 440 Hz and chord cases encoded as MP3; the current tone cases are WAV.
Also test quiet attacks, reverberant tails, intended pauses, different input lengths and a different encoder.
Record iOS version, source rate, returned frame count, seek state and whether the stream was complete.
Exercise both AVAudioFile and ExtAudioFile paths, with and without iTunSMPB.

The Lab capture taps final graph output after gain, fades and mixing, before hardware.
Its sidecar records route, rate, fades, dropped frames and format changes.
Reject captures with dropped frames or format changes before drawing timing conclusions.
Measure source alignment, retained length, boundary energy and discontinuities; then listen on the phone.
Output captures alone cannot prove which decoder removed delay; log decoded counts alongside them.
Success means fewer audible artificial gaps without lost attacks, tails, or intended pauses.
Until those captures exist, bounded trimming remains an experiment and unchanged playback remains the safe default.
