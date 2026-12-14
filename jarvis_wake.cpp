// One instance per microphone worker. Never emits a command or accesses the microphone.
#include "detect.h"
#include "vad_ggml.h"
#include <array>
#include <cstring>
#include <memory>

struct WakeEngine {
    SileroVad vad;
    whisper_context *ctx = nullptr;
    std::vector<LoadedKeyword> keywords{1};
    DetectScratch scratch;
    std::array<float,32000> pcm{};
    int quiet = 99, age = 99, frames = 0;
    ~WakeEngine() { if (ctx) whisper_free(ctx); }
    bool load(const std::string &dir) {
        auto p = whisper_context_default_params();
        p.use_gpu = false;
        if (!vad.load(dir+"/silero_vad.bin") ||
            !keywords[0].templates.load(dir+"/wake.tiny-Q8.bin")) return false;
        ctx = whisper_init_from_file_with_params((dir+"/ggml-tiny-Q8.bin").c_str(),p);
        if (!ctx) return false;
        whisper_set_encoder_only(ctx,true);
        keywords[0].threshold = .25f;
        scratch.init();
        return true;
    }
    bool step(const float *data) {
        constexpr int n = 512;
        std::memmove(pcm.data(),pcm.data()+n,(pcm.size()-n)*sizeof(float));
        std::memcpy(pcm.data()+pcm.size()-n,data,n*sizeof(float));
        if (age < 99) ++age;
        if (vad.process(data) > .5f) quiet=0;
        else if (quiet < 99) ++quiet;
        frames = (frames+1)%6;
        if ((frames==0 && quiet<6) || quiet==3) {
            const auto d = detect_once(ctx,keywords,pcm.data(),pcm.size(),scratch);
            // Reject matches from earlier speech still inside the rolling window.
            if (d.keyword_index==0 && d.end_frame>=86) age=0;
        }
        // Leave a short gap for a continued phrase, e.g. "Hey Jarvis send".
        if (quiet==7 && age<=10) { age=99; return true; }
        return false;
    }
};
extern "C" void *wake_open(const char *dir) noexcept {
    try {
        auto e=std::make_unique<WakeEngine>();
        return e->load(dir) ? e.release() : nullptr;
    } catch (...) {return nullptr;}
}
extern "C" int wake_frame(WakeEngine *e,const float *samples) noexcept {
    try { return e->step(samples); } catch (...) {return -1;}
}
extern "C" void wake_close(WakeEngine *e) {delete e;}
