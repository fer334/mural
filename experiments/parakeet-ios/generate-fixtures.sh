#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
mkdir -p BenchFixtures
voices=$(say -v '?')
voice_for() {
  printf '%s\n' "$voices" | awk -v locale="$1" '{for (i = 2; i < NF; i++) if ($i == locale) { for (j = 1; j < i; j++) printf "%s%s", (j == 1 ? "" : " "), $j; printf "\n"; exit }}'
}
make_clip() {
  local name=$1 locale=$2 sentence=$3 voice
  voice=$(voice_for "$locale")
  if [[ -z "$voice" ]]; then
    echo "Missing a voice for $locale; install at least one in macOS speech settings." >&2
    return 1
  fi
  say -v "$voice" -r 155 -o "$temp/$name.aiff" "$sentence"
  afconvert -f WAVE -d LEI16@16000 -c 1 "$temp/$name.aiff" "$temp/$name.wav"
}
make_clip clear en_US 'I bought a blue notebook for my English class.'
accent_locale=en_IN
for locale in en_IN en_GB en_AU; do
  if [[ -n "$(voice_for "$locale")" ]]; then
    accent_locale=$locale
    break
  fi
done
make_clip accent "$accent_locale" 'Could you help me practise this phrase one more time?'
make_clip mixed-en en_US 'My friend said'
make_clip mixed-es es_ES 'buenos días'
make_clip mixed-end en_US 'when we arrived at the station.'
python3 - "$temp" "$accent_locale" <<'PY'
import json
from pathlib import Path
import sys
import wave

root = Path(sys.argv[1])
fixtures = [
    ("clear", "US English synthetic speech", "I bought a blue notebook for my English class.", ("clear",)),
    ("accent", f"{sys.argv[2]} synthetic speech", "Could you help me practise this phrase one more time?", ("accent",)),
    ("mixed", "English–Spanish code-switch (synthetic splice)", "My friend said buenos días when we arrived at the station.", ("mixed-en", "mixed-es", "mixed-end")),
]
manifest = []
for name, label, reference, parts in fixtures:
    with wave.open(f"BenchFixtures/{name}.wav", "wb") as output:
        output.setparams((1, 2, 16_000, 0, "NONE", "not compressed"))
        for part in parts:
            with wave.open(str(root / f"{part}.wav"), "rb") as source:
                assert (source.getnchannels(), source.getsampwidth(), source.getframerate()) == (1, 2, 16_000)
                output.writeframes(source.readframes(source.getnframes()))
    manifest.append(dict(id=name, label=label, reference=reference))
Path("BenchFixtures/fixtures.json").write_text(json.dumps(manifest) + "\n", encoding="utf-8")
PY
