#pragma once

// The sound of the break: a folder and a file, joined by the compiler.
static const char *kBreak = "sounds/" "break.wav";

namespace Audio {
void play(const char *file);
void celebrate();
}
