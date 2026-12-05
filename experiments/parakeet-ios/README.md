# Parakeet Bench for iOS

This is a standalone, synthetic-audio compatibility probe for **iPhone 13 Pro Max / iOS 18.6.2**. It does not change Mural, access its conversation archive, send audio to a provider, or replace Gemini's transcript. The optional read-aloud pilot uses the microphone only when you start a recording. It does not yet establish the phone will run either model.

## Voice comparison pilot

After downloading a model (Wi-Fi recommended), use **Compare with your voice** and allow the microphone only when you deliberately start a read-aloud. Run the pilot in airplane mode to verify no network is required. Use the English phrases and the phrase that switches between English and Spanish. The benchmark does not save, export, or upload recorded audio. Its mic is separate from Mural and does not listen while you use Mural.

For comparison, read the same displayed phrase separately in Mural and optionally paste the learner's Gemini transcript into the bench. The bench compares each transcript to the displayed reference locally. This is a practical comparison of two separate reads, not a controlled benchmark on identical PCM; a pause or stumble may change the result. Compare the missing or changed words, not just WER: spelling variants can count as differences without being errors. Treat benchmark speed and thermal state separately from transcription accuracy.

## Build and run

1. Use an Apple Silicon Mac with Xcode 26 and macOS local speech voices for US English, another English locale (India, UK or Australia), and Spain Spanish. Run `bash experiments/parakeet-ios/generate-fixtures.sh` from the repo root. This builds three very short test WAVs in the app resources from scripted phrases, not recordings.
2. Build and sign `experiments/parakeet-ios/ParakeetBench.xcodeproj` for your physical iPhone, or re-sign the unsigned IPA from the dedicated workflow. It has its own bundle ID, so it can coexist with Mural.
3. In the bench, choose **Ultra**, confirm the download (about 630 MB) on Wi-Fi, then turn on airplane mode and manually ensure Wi-Fi is off. Tap **Run offline benchmark**. Record the model-load time, both WER/latency passes, thermal state and actual device/iOS. If installation fails, retry on Wi-Fi or delete partial files; the benchmark will not attempt recovery over the network. Repeat with **Redux** (about 220 MB) on the same phone.
4. Force quit and relaunch for two more offline load/run cycles. Use Xcode Instruments (Allocations / VM Tracker on the physical phone) during a signed, profileable run if available, and manually check free space before/after download/delete. Keep the device within the same thermal/Low Power Mode conditions between versions. The bench reports thermal state, not peak memory or a temperature in degrees.

WER here is edits divided by reference words across three synthetic clips (punctuation ignored; apostrophes and accents retained). The English–Spanish clip is a synthetic splice: this is a smoke test for code-switching, not accuracy evidence for speakers with accents. Repeating a phrase is not additional evidence for WER. For a go/no-go decision compare a larger consented, labeled clip set against Gemini, not just these three utterances; record false pedagogical corrections as well as WER. Do not reuse personal session audio for a new provider.

## Gate before modifying Mural

- Require both offline runs and device memory/thermal checks. One crash, memory warning/termination, or serious/critical thermal state is a no-go for automatic use; leave the experiment off. A device below the stated OS floor is unsupported; no A15 benchmark is claimed.
- If the phone handles a model and it improves transcripts, add a separate opt-in post-call refinement. Collect only learner PCM after the existing half-duplex and Mute gates, bounded per call and RAM-only; no new audio taps, route change, buffering of playback or disk audio. Start with a hard cap (e.g. 60 seconds of 16 kHz mono PCM16, ~1.9 MB) and discard on logout/background/withdrawal or if over cap. Test echo, speaker, mute, interruption, repeat and timeout on Fer's phone.
- Run refinement without altering the original Gemini transcript or its offsets. Show the result as a preview and keep Gemini as the fallback if the model is absent, corrupt, slow or fails. Don't use unverified refinements to produce corrections. Download/delete model weights outside the IPA, outside backups, and without sending audio. Revalidate loading and storage after OS/app updates.

## Pinned inputs

- [FluidAudio v0.17.7 source](https://github.com/FluidInference/FluidAudio/tree/503b4bd1bbf7220882de39fe8ae6716aae4132da) and its [Ultra documentation](https://github.com/FluidInference/FluidAudio/blob/v0.17.7/Documentation/ASR/ParakeetUltra.md): Ultra requires iOS 17+; Redux requires iOS 18+. Those are OS floors, not A15 performance guarantees.
- [Ultra model snapshot](https://huggingface.co/FluidInference/parakeet-ultra-coreml/tree/95eaa59a39d4394f047a4dc5cce480388a60d1b6) and [Redux model snapshot](https://huggingface.co/FluidInference/parakeet-redux-coreml/tree/8c5ef97a29cd120dc76b354b3f22b7fec3b486f9). The downloader pins those revisions and checks the explicitly staged vocabulary's SHA-256; the run uses the SDK's local-only loader. Files live in the standalone app's cache and iOS can purge them. Delete removes the app's downloaded/partial files, not any OS-managed Core ML caches.
