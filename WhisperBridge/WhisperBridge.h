// WhisperBridge umbrella header.
//
// This header is the ONLY C surface the Swift side (and the
// app target) ever sees. It declares plain C functions over
// an opaque context and deliberately does NOT include
// whisper.h or ggml.h: llama.xcframework and
// whisper.xcframework both ship ggml headers whose
// ggml_type/ggml_op definitions differ, and any Swift
// compilation that loads both clang modules fails with a
// redefinition conflict. Keeping ggml types out of this
// header keeps whisper's ggml inside WhisperShim.c's C
// compilation unit, where llama's headers never reach.
#ifndef WHISPERBRIDGE_H
#define WHISPERBRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

/// Opaque whisper context wrapper (defined in WhisperShim.c).
typedef struct WBWhisperContext WBWhisperContext;

/// Load a ggml whisper model. Returns NULL on failure.
WBWhisperContext *WBWhisperCreate(const char *modelPath);

/// Free a context created by WBWhisperCreate. NULL-safe.
void WBWhisperFree(WBWhisperContext *context);

/// Transcribe 16 kHz mono Float32 samples. `language` is a
/// whisper language code ("zh"); `nThreads` <= 0 keeps the
/// whisper default. Returns 0 on success, non-zero otherwise.
int WBWhisperTranscribe(WBWhisperContext *context,
                        const float *samples,
                        int sampleCount,
                        const char *language,
                        int nThreads);

/// Number of segments from the last transcription.
int WBWhisperSegmentCount(WBWhisperContext *context);

/// Text of segment `index` (owned by the context; valid
/// until the next transcription or free). NULL if absent.
const char *WBWhisperSegmentText(WBWhisperContext *context, int index);

#ifdef __cplusplus
}
#endif

#endif /* WHISPERBRIDGE_H */
