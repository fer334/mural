# Parakeet Ultra after-call review on iOS

This experimental build leaves Gemini Live as the conversation provider. The local preview, original Gemini transcript, and review/correction workflow are separate; running the experiment never replaces or edits a stored transcript. No change in Android or on the server.

## Test on a physical iPhone

1. In Mural, with a personal Google AI Studio key selected, open **Settings → Conversation → Local transcript review**. Use Wi-Fi to download Ultra (about 630 MB). The bench app and Mural cannot share iOS app storage, so an existing bench download is not reused here.
2. Tap **Enable for next Gemini call** and accept the one-call notice. Start a regular call, wait for Gemini to stop speaking, and say two or three phrases. Try Mute briefly. End the call and return to **Local transcript review** within three minutes. Try a call without opting in as a negative control.
3. Tap **Transcribe locally**. Wait for the cold model load. Check the local preview. The displayed Gemini excerpt may span a different window; it is not intended as a quantitative quality comparison. Confirm the original is unchanged in **Words → Past conversations**.
4. Repeat while deliberately discarding the local review, starting a fresh call, changing provider, and sending Mural to the background. These actions clear or invalidate the temporary copy without discarding the Gemini transcript.

At most 60 seconds of PCM sent to Gemini after its existing mute and echo gates are kept in RAM. Appends stop at that limit; no raw audio is written to disk or sent to another provider. The model is not part of the IPA and can be removed from Settings. Local processing uses pinned FluidAudio and the same model snapshot as Parakeet Bench. Running an offline review does not make the conversation itself offline. More extensive quality, memory and latency measurement is required before enabling the review by default.
