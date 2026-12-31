// SPDX-License-Identifier: GPL-2.0-only
// Convert one CRC32-checked ARM64 XZ stream to a deterministic gzip stream.
#include <lzma.h>
#include <stdio.h>
#include <zlib.h>

#define MIB (1024U * 1024U)
static unsigned char input[65536], raw[65536], output[65536];

static int convert(lzma_stream *xz, z_stream *gz)
{
	int eof = 0;

	for (;;) {
		lzma_ret status;
		int finish, ret;

		if (!xz->avail_in && !eof) {
			xz->next_in = input;
			xz->avail_in = fread(input, 1, sizeof(input), stdin);
			if (ferror(stdin))
				return 1;
			eof = feof(stdin);
		}
		xz->next_out = raw;
		xz->avail_out = sizeof(raw);
		status = lzma_code(xz, eof ? LZMA_FINISH : LZMA_RUN);
		if (status != LZMA_OK && status != LZMA_STREAM_END)
			return 1;
		if (xz->total_out > 128 * MIB)
			return 1;

		finish = status == LZMA_STREAM_END;
		if (finish && (!xz->total_out || xz->avail_in ||
		    fgetc(stdin) != EOF || ferror(stdin) ||
		    lzma_get_check(xz) != LZMA_CHECK_CRC32))
			return 1;

		gz->next_in = raw;
		gz->avail_in = sizeof(raw) - xz->avail_out;
		while (gz->avail_in || finish) {
			size_t n;

			gz->next_out = output;
			gz->avail_out = sizeof(output);
			ret = deflate(gz, finish ? Z_FINISH : Z_NO_FLUSH);
			if (ret != Z_OK && ret != Z_STREAM_END)
				return 1;
			n = sizeof(output) - gz->avail_out;
			if (fwrite(output, 1, n, stdout) != n)
				return 1;
			if (ret == Z_STREAM_END)
				return fflush(stdout) != 0;
		}
	}
}

int main(void)
{
	lzma_stream xz = LZMA_STREAM_INIT;
	z_stream gz = { 0 };
	int result = 1;

	if (lzma_stream_decoder(&xz, 40 * MIB, LZMA_TELL_UNSUPPORTED_CHECK)
	    != LZMA_OK)
		return 1;
	if (deflateInit2(&gz, 9, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY)
	    == Z_OK) {
		result = convert(&xz, &gz);
		deflateEnd(&gz);
	}
	lzma_end(&xz);
	return result;
}
