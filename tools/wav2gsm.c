/* SPDX-License-Identifier: MIT
 *
 * Host-side helper: re-encode a mono WAV file as WAV/GSM 6.10.
 *
 * Used at build time to shrink ekho-data/alphabet/[a-z].wav (PCM16, ~353 KB in
 * total) to the same GSM 6.10 encoding as pinyin.voice (~36 KB in total).
 *
 * Usage: wav2gsm input.wav output.wav
 */
#include <sndfile.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: %s input.wav output.wav\n", argv[0]);
    return 2;
  }

  SF_INFO in_info;
  memset(&in_info, 0, sizeof(in_info));
  SNDFILE *in = sf_open(argv[1], SFM_READ, &in_info);
  if (!in || in_info.frames <= 0 || in_info.channels != 1) {
    fprintf(stderr, "open input failed: %s\n", argv[1]);
    if (in) sf_close(in);
    return 1;
  }
  short *buf = (short *)malloc((size_t)in_info.frames * sizeof(short));
  if (!buf) {
    sf_close(in);
    return 1;
  }
  sf_count_t n = sf_readf_short(in, buf, in_info.frames);
  sf_close(in);
  if (n <= 0) {
    free(buf);
    return 1;
  }

  SF_INFO out_info;
  memset(&out_info, 0, sizeof(out_info));
  out_info.samplerate = in_info.samplerate;
  out_info.channels = 1;
  out_info.format = SF_FORMAT_WAV | SF_FORMAT_GSM610;
  SNDFILE *out = sf_open(argv[2], SFM_WRITE, &out_info);
  if (!out) {
    fprintf(stderr, "open output failed: %s (%s)\n", argv[2], sf_strerror(NULL));
    free(buf);
    return 1;
  }
  sf_writef_short(out, buf, n);
  sf_close(out);
  free(buf);

  /* Read back to make sure the result is a valid GSM 6.10 WAV. */
  SF_INFO chk;
  memset(&chk, 0, sizeof(chk));
  SNDFILE *v = sf_open(argv[2], SFM_READ, &chk);
  if (!v || chk.frames <= 0 || chk.samplerate != in_info.samplerate ||
      (chk.format & SF_FORMAT_SUBMASK) != SF_FORMAT_GSM610) {
    if (v) sf_close(v);
    fprintf(stderr, "verify failed: %s\n", argv[2]);
    return 1;
  }
  sf_close(v);
  return 0;
}
