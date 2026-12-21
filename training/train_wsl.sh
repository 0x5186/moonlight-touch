#!/usr/bin/env bash
set -euo pipefail
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
venv="${HOME}/.cache/moonlight-neural/coreml-venv"
prepare_only=false
for arg in "$@"; do
  if [[ "$arg" == "--prepare-only" ]]; then prepare_only=true; fi
done
if [[ ! -x "$venv/bin/python" ]] || ! "$venv/bin/python" -m pip --version >/dev/null 2>&1; then
  if ! python3 -m venv --clear "$venv"; then
    echo 'Installe python3-venv et réessaie : sudo apt update && sudo apt install -y python3-venv libgl1 libglib2.0-0' >&2
    exit 1
  fi
fi
py="$venv/bin/python"
if $prepare_only; then
  if ! "$py" -c 'from PIL import Image' >/dev/null 2>&1; then
    "$py" -m pip install 'Pillow>=10,<14'
  fi
else
  fingerprint="$(sha256sum "$script_dir/requirements-coreml.txt" | cut -d' ' -f1)-torch2.7.0-cpu"
  if [[ ! -f "$venv/.neural-dependencies" || "$(cat "$venv/.neural-dependencies")" != "$fingerprint" ]]; then
    echo 'Première installation des dépendances CPU (connexion Internet requise, téléchargement potentiellement volumineux).'
    "$py" -m pip install --upgrade pip
    "$py" -m pip install --index-url https://download.pytorch.org/whl/cpu 'torch==2.7.0' 'torchvision==0.22.0'
    "$py" -m pip install -r "$script_dir/requirements-coreml.txt"
    printf '%s\n' "$fingerprint" > "$venv/.neural-dependencies"
  fi
fi
exec "$py" "$script_dir/train_coreml.py" "$@"
