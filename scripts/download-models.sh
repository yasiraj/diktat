#!/bin/zsh
# Downloads Diktat's three speech models (about 1 GB) from pinned revisions and checks every file's SHA-256.
# Files that are already right are skipped. Each download goes to a temporary file first.
# DIKTAT_MODELS_DIR=/some/dir installs somewhere other than Diktat's support folder.
set -eu
DIR="${DIKTAT_MODELS_DIR:-$HOME/Library/Application Support/Diktat}"
HF=https://huggingface.co
mkdir -p "$DIR"
TMP=$(mktemp "$DIR/.download.XXXXXX")
trap 'rm -f "$TMP"' EXIT

sha() { shasum -a 256 "$1" | cut -d' ' -f1 }

# fetch <sha256> <url> <destination under DIR>
fetch() {
    local dest="$DIR/$3"
    if [[ -f "$dest" && $(sha "$dest") == $1 ]]; then echo "ok       $3"; return; fi
    echo "download $3"
    curl -fL --retry 3 --progress-bar -o "$TMP" "$2"
    if [[ $(sha "$TMP") != $1 ]]; then echo "checksum mismatch for $3" >&2; exit 1; fi
    mkdir -p "${dest:h}"
    mv -f "$TMP" "$dest"
}

fetch ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb \
    $HF/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin \
    ggml-small-q5_1.bin
fetch 2a9025afb6e825fc4ae6a46671e0cb2f43e62f1dec87270deea6fe61b5285a20 \
    $HF/NbAiLab/nb-whisper-small/resolve/e9bb5cb83cb74c96239fd506163aa97cff2fce4c/ggml-model-q5_0.bin \
    ggml-nb-whisper-small-q5_0.bin

PK=$HF/FluidInference/parakeet-ultra-coreml/resolve/95eaa59a39d4394f047a4dc5cce480388a60d1b6
# The vocabulary comes last: Diktat treats the model as installed only when it is there.
fetch fe92b6cfaa012abd5248c0bc877832f19807015abffc60d87b8ccc8ccb48b3b5 \
    $PK/Decoder.mlmodelc/analytics/coremldata.bin parakeet-ultra/Decoder.mlmodelc/analytics/coremldata.bin
fetch 3b06e66768f0df7e21795f50e2b29300e33eeb1a2579dc42c695279c2d308497 \
    $PK/Decoder.mlmodelc/coremldata.bin parakeet-ultra/Decoder.mlmodelc/coremldata.bin
fetch 956f600207f88396017ca5c96cfa3acd5bfee60835a5b44b762e033a8fb28955 \
    $PK/Decoder.mlmodelc/model.mil parakeet-ultra/Decoder.mlmodelc/model.mil
fetch 02a0d219f281b9665bc10c8768649403b2eebbbf4b44c627041d948e0de11bb4 \
    $PK/Decoder.mlmodelc/weights/weight.bin parakeet-ultra/Decoder.mlmodelc/weights/weight.bin
fetch d87101d824d6723cf95304da33755c3c60e762663b9ef2b0c4bd0aa166a09a0d \
    $PK/Encoder.mlmodelc/analytics/coremldata.bin parakeet-ultra/Encoder.mlmodelc/analytics/coremldata.bin
fetch 397a84a4062f563cbc5f56077c674f09a61d85be5090f61d2f1932afb92ac0fe \
    $PK/Encoder.mlmodelc/coremldata.bin parakeet-ultra/Encoder.mlmodelc/coremldata.bin
fetch f5d601568a4171d99a314c0fe3f6bc67715da2623732a3fb566e050ea83e5848 \
    $PK/Encoder.mlmodelc/model.mil parakeet-ultra/Encoder.mlmodelc/model.mil
fetch 315ba01f33cadbf601d43ac7f5c86208b7aa75fdaa34705c9869d5abe3521c9b \
    $PK/Encoder.mlmodelc/weights/weight.bin parakeet-ultra/Encoder.mlmodelc/weights/weight.bin
fetch 68d38ca646aebafa7a9329e2efda50f5767c49e89fdb5f77f212072bb66f97c4 \
    $PK/JointDecisionv3.mlmodelc/analytics/coremldata.bin parakeet-ultra/JointDecisionv3.mlmodelc/analytics/coremldata.bin
fetch 5e3af5a4ce686f6c237cadbd9284e10d333bc0e1546633cd0e430e6194044bc4 \
    $PK/JointDecisionv3.mlmodelc/coremldata.bin parakeet-ultra/JointDecisionv3.mlmodelc/coremldata.bin
fetch 791b3c3cf3eb2079c84623fc880f6bba008d1366e5f8b03e9a8ed8bd4d7194a0 \
    $PK/JointDecisionv3.mlmodelc/model.mil parakeet-ultra/JointDecisionv3.mlmodelc/model.mil
fetch 3f310b85b82341c53ec383025ab094a4e462ee1c592e1ad7c6bfe39cff66ca25 \
    $PK/JointDecisionv3.mlmodelc/weights/weight.bin parakeet-ultra/JointDecisionv3.mlmodelc/weights/weight.bin
fetch c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d \
    $PK/Preprocessor.mlmodelc/analytics/coremldata.bin parakeet-ultra/Preprocessor.mlmodelc/analytics/coremldata.bin
fetch dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d \
    $PK/Preprocessor.mlmodelc/coremldata.bin parakeet-ultra/Preprocessor.mlmodelc/coremldata.bin
fetch 2a98699e22d279dd37fa1d238aeb1c6db1df0d6fad687775324157689d8f3acf \
    $PK/Preprocessor.mlmodelc/metadata.json parakeet-ultra/Preprocessor.mlmodelc/metadata.json
fetch 4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93 \
    $PK/Preprocessor.mlmodelc/model.mil parakeet-ultra/Preprocessor.mlmodelc/model.mil
fetch 129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea \
    $PK/Preprocessor.mlmodelc/weights/weight.bin parakeet-ultra/Preprocessor.mlmodelc/weights/weight.bin
fetch 7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735 \
    $PK/parakeet_vocab.json parakeet-ultra/parakeet_vocab.json

echo "Models are in $DIR"
