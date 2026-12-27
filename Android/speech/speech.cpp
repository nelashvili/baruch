// The speech models, for Kotlin (see Speech.kt): Silero finds speech, a small Whisper tells languages apart, Parakeet
// writes English a Whisper tuned for Hebrew writes Hebrew, and CAM++ tells voices apart. All sound is 16 kHz mono. Not safe to call from two
// threads at once.
#include "sherpa-onnx/c-api/c-api.h"
#include "whisper.h"
#include <cmath>
#include <fstream>
#include <jni.h>
#include <string>
#include <vector>

// whisper.cpp's own tool for this, built in.
int quantize_main(int argc, char ** argv);

namespace {
constexpr int RATE = 16000;
constexpr int SILERO_STEP = 512;

struct Speech {
    const SherpaOnnxVoiceActivityDetector * silero = nullptr;
    const SherpaOnnxOfflineRecognizer * parakeet = nullptr;
    const SherpaOnnxSpeakerEmbeddingExtractor * voices = nullptr;
    whisper_context * languages = nullptr;
    whisper_context * hebrew = nullptr;
    int threads = 4;

    ~Speech() {
        if (silero) SherpaOnnxDestroyVoiceActivityDetector(silero);
        if (parakeet) SherpaOnnxDestroyOfflineRecognizer(parakeet);
        if (voices) SherpaOnnxDestroySpeakerEmbeddingExtractor(voices);
        if (languages) whisper_free(languages);
        if (hebrew) whisper_free(hebrew);
    }
};

Speech * of(jlong pointer) { return reinterpret_cast<Speech *>(pointer); }

std::vector<float> samples(JNIEnv * env, jfloatArray from) {
    std::vector<float> all(env->GetArrayLength(from));
    env->GetFloatArrayRegion(from, 0, all.size(), all.data());
    return all;
}

// NewStringUTF wants a UTF-8 of its own, so text goes over as plain bytes.
jobjectArray heard(JNIEnv * env, const std::string & text, float sureness) {
    auto bytes = env->NewByteArray(text.size());
    env->SetByteArrayRegion(bytes, 0, text.size(), reinterpret_cast<const jbyte *>(text.data()));
    auto number = env->NewFloatArray(1);
    env->SetFloatArrayRegion(number, 0, 1, &sureness);
    auto both = env->NewObjectArray(2, env->FindClass("java/lang/Object"), nullptr);
    env->SetObjectArrayElement(both, 0, bytes);
    env->SetObjectArrayElement(both, 1, number);
    return both;
}

whisper_context * open(const std::string & path) {
    auto options = whisper_context_default_params();
    options.use_gpu = false;
    return whisper_init_from_file_with_params(path.c_str(), options);
}
}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL Java_com_elashvili_baruch_Speech_load(JNIEnv * env, jobject, jstring folder, jint threads) {
    whisper_log_set([](ggml_log_level, const char *, void *) {}, nullptr);
    const char * chars = env->GetStringUTFChars(folder, nullptr);
    const std::string in = std::string(chars) + "/";
    env->ReleaseStringUTFChars(folder, chars);
    auto speech = new Speech;
    speech->threads = threads;

    const std::string silero = in + "silero.onnx";
    SherpaOnnxVadModelConfig vad = {};
    vad.silero_vad.model = silero.c_str();
    vad.silero_vad.threshold = 0.5f;
    vad.silero_vad.min_silence_duration = 0.1f;
    vad.silero_vad.min_speech_duration = 0.1f;
    vad.silero_vad.max_speech_duration = 20;
    vad.silero_vad.window_size = SILERO_STEP;
    vad.sample_rate = RATE;
    vad.num_threads = 1;
    vad.provider = "cpu";
    speech->silero = SherpaOnnxCreateVoiceActivityDetector(&vad, 60);

    const std::string p = in + "parakeet/";
    const std::string encoder = p + "encoder.int8.onnx", decoder = p + "decoder.int8.onnx", joiner = p + "joiner.int8.onnx", tokens = p + "tokens.txt";
    SherpaOnnxOfflineRecognizerConfig config = {};
    config.feat_config = {RATE, 80};
    config.model_config.transducer = {encoder.c_str(), decoder.c_str(), joiner.c_str()};
    config.model_config.tokens = tokens.c_str();
    config.model_config.model_type = "nemo_transducer";
    config.model_config.num_threads = threads;
    config.model_config.provider = "cpu";
    config.decoding_method = "greedy_search";
    speech->parakeet = SherpaOnnxCreateOfflineRecognizer(&config);

    const std::string voices = in + "voices.onnx";
    SherpaOnnxSpeakerEmbeddingExtractorConfig voice = {};
    voice.model = voices.c_str();
    voice.num_threads = 2;
    voice.provider = "cpu";
    speech->voices = SherpaOnnxCreateSpeakerEmbeddingExtractor(&voice);

    speech->languages = open(in + "languages.bin");
    speech->hebrew = open(in + "hebrew.bin");
    // It is only there for those who speak it. One that is there must work.
    const bool lacksHebrew = !std::ifstream(in + "hebrew.bin").good();
    if (speech->silero && speech->parakeet && speech->voices && speech->languages && (speech->hebrew || lacksHebrew)) return reinterpret_cast<jlong>(speech);
    delete speech;
    return 0;
}

JNIEXPORT jboolean JNICALL Java_com_elashvili_baruch_Speech_shrink(JNIEnv * env, jclass, jstring from, jstring into) {
    auto text = [env](jstring string) {
        const char * chars = env->GetStringUTFChars(string, nullptr);
        std::string copy = chars;
        env->ReleaseStringUTFChars(string, chars);
        return copy;
    };
    std::string all[] = {"quantize", text(from), text(into), "q8_0"};
    char * arguments[] = {all[0].data(), all[1].data(), all[2].data(), all[3].data()};
    return quantize_main(4, arguments) == 0;
}

JNIEXPORT void JNICALL Java_com_elashvili_baruch_Speech_unload(JNIEnv *, jobject, jlong pointer) { delete of(pointer); }

/// Seconds of speech.
JNIEXPORT jfloat JNICALL Java_com_elashvili_baruch_Speech_spoken(JNIEnv * env, jobject, jlong pointer, jfloatArray sound) {
    auto vad = of(pointer)->silero;
    const auto all = samples(env, sound);
    SherpaOnnxVoiceActivityDetectorReset(vad);
    // One step at a time: it judges everything it gets at once as a whole.
    for (size_t at = 0; at + SILERO_STEP <= all.size(); at += SILERO_STEP) SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, &all[at], SILERO_STEP);
    SherpaOnnxVoiceActivityDetectorFlush(vad);
    int spoken = 0;
    while (!SherpaOnnxVoiceActivityDetectorEmpty(vad)) {
        auto part = SherpaOnnxVoiceActivityDetectorFront(vad);
        spoken += part->n;
        SherpaOnnxDestroySpeechSegment(part);
        SherpaOnnxVoiceActivityDetectorPop(vad);
    }
    return float(spoken) / RATE;
}

/// Null if there is too little sound.
JNIEXPORT jfloatArray JNICALL Java_com_elashvili_baruch_Speech_voice(JNIEnv * env, jobject, jlong pointer, jfloatArray sound) {
    auto voices = of(pointer)->voices;
    const auto all = samples(env, sound);
    auto stream = SherpaOnnxSpeakerEmbeddingExtractorCreateStream(voices);
    SherpaOnnxOnlineStreamAcceptWaveform(stream, RATE, all.data(), all.size());
    SherpaOnnxOnlineStreamInputFinished(stream);
    jfloatArray result = nullptr;
    if (SherpaOnnxSpeakerEmbeddingExtractorIsReady(voices, stream)) {
        auto numbers = SherpaOnnxSpeakerEmbeddingExtractorComputeEmbedding(voices, stream);
        const int count = SherpaOnnxSpeakerEmbeddingExtractorDim(voices);
        result = env->NewFloatArray(count);
        env->SetFloatArrayRegion(result, 0, count, numbers);
        SherpaOnnxSpeakerEmbeddingExtractorDestroyEmbedding(numbers);
    }
    SherpaOnnxDestroyOnlineStream(stream);
    return result;
}

/// How likely it is that the language is English, from 0 to 1.
JNIEXPORT jfloat JNICALL Java_com_elashvili_baruch_Speech_likelyEnglish(JNIEnv * env, jobject, jlong pointer, jfloatArray sound) {
    auto speech = of(pointer);
    const auto all = samples(env, sound);
    std::vector<float> chances(whisper_lang_max_id() + 1);
    if (whisper_pcm_to_mel(speech->languages, all.data(), all.size(), speech->threads) != 0) return 0;
    if (whisper_lang_auto_detect(speech->languages, 0, speech->threads, chances.data()) < 0) return 0;
    return chances[whisper_lang_id("en")];
}

/// The text, and how sure Parakeet is of it from 0 to 1.
JNIEXPORT jobjectArray JNICALL Java_com_elashvili_baruch_Speech_english(JNIEnv * env, jobject, jlong pointer, jfloatArray sound) {
    auto parakeet = of(pointer)->parakeet;
    auto all = samples(env, sound);
    all.resize(all.size() + RATE * 3 / 10);  // It can miss a word that ends with the clip.
    auto stream = SherpaOnnxCreateOfflineStream(parakeet);
    SherpaOnnxAcceptWaveformOffline(stream, RATE, all.data(), all.size());
    SherpaOnnxDecodeOfflineStream(parakeet, stream);
    auto result = SherpaOnnxGetOfflineStreamResult(stream);
    const std::string text = result->text ? result->text : "";
    float sum = 0;
    if (result->ys_log_probs) for (int i = 0; i < result->count; i++) sum += result->ys_log_probs[i];
    const float sureness = result->ys_log_probs && result->count > 0 ? std::exp(sum / result->count) : 0;
    SherpaOnnxDestroyOfflineRecognizerResult(result);
    SherpaOnnxDestroyOfflineStream(stream);
    return heard(env, text, sureness);
}

/// The text, and Whisper's average log probability. `window` is how much it listens to, in steps of 20 ms; null if it failed.
JNIEXPORT jobjectArray JNICALL Java_com_elashvili_baruch_Speech_hebrew(JNIEnv * env, jobject, jlong pointer, jfloatArray sound, jint window) {
    auto speech = of(pointer);
    const auto all = samples(env, sound);
    auto options = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    options.n_threads = speech->threads;
    options.language = "he";
    options.audio_ctx = window;
    options.no_context = true;
    options.suppress_nst = true;
    // Nobody speaks this fast. When Whisper gets stuck repeating itself, this ends it.
    options.single_segment = true;
    options.max_tokens = 15 + 12 * all.size() / RATE;
    options.temperature_inc = 0;  // Trying again at other temperatures could hold up the call for a long time.
    options.print_progress = options.print_realtime = options.print_timestamps = false;
    if (whisper_full(speech->hebrew, options, all.data(), all.size()) != 0) return nullptr;
    std::string text;
    double sum = 0;
    int count = 0;
    for (int i = 0; i < whisper_full_n_segments(speech->hebrew); i++) {
        text += whisper_full_get_segment_text(speech->hebrew, i);
        for (int t = 0; t < whisper_full_n_tokens(speech->hebrew, i); t++) {
            const auto token = whisper_full_get_token_data(speech->hebrew, i, t);
            if (token.id >= whisper_token_eot(speech->hebrew)) continue;  // Its marks for time aren't words, and it is never sure of them.
            sum += token.plog;
            count++;
        }
    }
    return heard(env, text, count > 0 ? sum / count : 0);
}
}
