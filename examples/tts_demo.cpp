// SPDX-License-Identifier: MIT
// Minimal example of calling Ekho from your own program.
//
//   tts_demo "UTF-8 中文文本" /path/to/output.mp3   (or .wav)
//
// Built by ./build.sh into build/tts_demo. It uses the same libekho.a and
// voice data as the ekho command-line tool.
#include "ekho.h"

#include <cstdio>
#include <cstring>
#include <string>

static bool ends_with(const std::string& s, const char* suffix) {
  const size_t n = std::strlen(suffix);
  return s.size() >= n && s.compare(s.size() - n, n, suffix) == 0;
}

int main(int argc, char** argv) {
  if (argc != 3 || argv[1][0] == '\0') {
    std::fprintf(stderr, "Usage: %s 'UTF-8 text' output.mp3|output.wav\n", argv[0]);
    return 2;
  }
  const std::string text = argv[1];
  const std::string out = argv[2];

  ekho::Ekho tts;
  if (tts.setVoice("Mandarin") != 0) {
    std::fprintf(stderr, "Failed to load Mandarin voice; check EKHO_DATA_PATH.\n");
    return 1;
  }

  const int rc = ends_with(out, ".wav") ? tts.saveWav(text, out) : tts.saveMp3(text, out);
  if (rc != 0) {
    std::fprintf(stderr, "Synthesis failed: %d\n", rc);
    return 1;
  }

  FILE* f = std::fopen(out.c_str(), "rb");
  long size = -1;
  if (f) {
    std::fseek(f, 0, SEEK_END);
    size = std::ftell(f);
    std::fclose(f);
  }
  if (size <= 0) {
    std::fprintf(stderr, "Output is empty: %s\n", out.c_str());
    return 1;
  }
  std::printf("Saved %s (%ld bytes)\n", out.c_str(), size);
  return 0;
}
