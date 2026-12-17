// SPDX-License-Identifier: MIT
// Ekho 9.0 example: UTF-8 text -> WAV. Run one instance at a time.
// Build against the exact target-built Ekho headers, generated config.h,
// libekho.a, libsndfile, libespeak-ng and libsonic.
#include "ekho.h"
#include <cstdio>
#include <cstring>
#include <sndfile.h>
#include <sys/stat.h>

int main(int argc, char** argv) {
    if (argc != 3 || argv[1][0] == '\0') {
        std::fprintf(stderr, "Usage: %s 'UTF-8 text' new-output.wav\n", argv[0]);
        return 2;
    }
    // Refuse an existing path, so validation cannot accidentally accept an old WAV.
    struct stat st;
    if (lstat(argv[2], &st) == 0) {
        std::fprintf(stderr, "Output already exists: %s\n", argv[2]);
        return 2;
    }
    ekho::Ekho tts;
    if (tts.setVoice("Mandarin") != 0) {
        std::fprintf(stderr, "Failed to load Mandarin voice; check EKHO_DATA_PATH.\n");
        return 1;
    }
    const int rc = tts.saveWav(argv[1], argv[2]);
    if (rc != 0) {
        std::fprintf(stderr, "saveWav failed: %d\n", rc);
        return 1;
    }
    // Ekho 9.0 does not propagate every internal failure via its return value.
    // This checks structure and nonempty audio, not pronunciation or audibility.
    SF_INFO info;
    std::memset(&info, 0, sizeof(info));
    SNDFILE* wave = sf_open(argv[2], SFM_READ, &info);
    if (!wave) {
        std::fprintf(stderr, "Output is not a readable audio file: %s\n", sf_strerror(NULL));
        return 1;
    }
    const bool valid = info.frames > 0 && info.channels > 0 && info.samplerate > 0;
    sf_close(wave);
    if (!valid) {
        std::fprintf(stderr, "Output contains no usable audio frames.\n");
        return 1;
    }
    std::printf("Saved %s: %d Hz, %d channel(s), %lld frames\n", argv[2],
                info.samplerate, info.channels, static_cast<long long>(info.frames));
    return 0;
}
