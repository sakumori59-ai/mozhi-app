// C shim over whisper.cpp — the only compilation unit in
// the project that includes whisper.h (and therefore
// whisper's ggml.h). See WhisperBridge.h for why ggml must
// stay confined to this file: the app target compiles
// against llama's ggml, and the two ggml_type definitions
// cannot coexist in one Swift/clang module graph.
#include "WhisperBridge.h"

#include <stdlib.h>

#include <whisper/whisper.h>

struct WBWhisperContext {
    struct whisper_context *context;
};

WBWhisperContext *WBWhisperCreate(const char *modelPath) {
    if (modelPath == NULL) {
        return NULL;
    }
    struct whisper_context_params params = whisper_context_default_params();
    params.use_gpu = true;
    struct whisper_context *context =
        whisper_init_from_file_with_params(modelPath, params);
    if (context == NULL) {
        return NULL;
    }
    WBWhisperContext *wrapper = malloc(sizeof(*wrapper));
    if (wrapper == NULL) {
        whisper_free(context);
        return NULL;
    }
    wrapper->context = context;
    return wrapper;
}

void WBWhisperFree(WBWhisperContext *context) {
    if (context == NULL) {
        return;
    }
    whisper_free(context->context);
    free(context);
}

int WBWhisperTranscribe(WBWhisperContext *context,
                        const float *samples,
                        int sampleCount,
                        const char *language,
                        int nThreads) {
    if (context == NULL || samples == NULL || sampleCount <= 0) {
        return -1;
    }
    struct whisper_full_params params =
        whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.translate = false;
    params.no_context = true;
    params.single_segment = false;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_timestamps = false;
    params.suppress_blank = true;
    params.language = language;
    if (nThreads > 0) {
        params.n_threads = nThreads;
    }
    return whisper_full(context->context, params, samples, sampleCount);
}

int WBWhisperSegmentCount(WBWhisperContext *context) {
    if (context == NULL) {
        return 0;
    }
    return whisper_full_n_segments(context->context);
}

const char *WBWhisperSegmentText(WBWhisperContext *context, int index) {
    if (context == NULL) {
        return NULL;
    }
    return whisper_full_get_segment_text(context->context, index);
}
