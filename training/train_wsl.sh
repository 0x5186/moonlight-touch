#!/usr/bin/env bash
set -euo pipefail
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
venv="${HOME}/.cache/moonlight-neural/coreml-venv"
prepare_only=false
export_only=false
check_cuda=false
device=cpu
if [[ $# == 1 && "$1" == --check-cuda ]]; then check_cuda=true; device=0; fi
expect_device=false
for arg in "$@"; do
  if $expect_device; then
    device="$arg"
    expect_device=false
    continue
  fi
  case "$arg" in
    --check-cuda) if ! $check_cuda; then echo 'Utilise --check-cuda seul pour vérifier CUDA sans lancer d’entraînement.' >&2; exit 2; fi ;;
    --prepare-only) prepare_only=true ;;
    --export-only|--export-only=*) export_only=true ;;
    --device) expect_device=true ;;
    --device=*) device="${arg#--device=}" ;;
  esac
done
if $expect_device || [[ "$device" != cpu && "$device" != 0 ]]; then
  echo 'Indique --device cpu ou --device 0 (GPU NVIDIA).' >&2
  exit 2
fi
if [[ "$device" == 0 ]] && { $prepare_only || $export_only; }; then
  echo '--device 0 sert uniquement à entraîner un modèle. Préparation et export restent sur CPU.' >&2
  exit 2
fi
torch_channel=cpu
if [[ "$device" == 0 ]]; then torch_channel=cu126; fi
python_cmd=python3
if ! $prepare_only; then
  python_cmd="${NEURAL_PYTHON:-python3}"
  if [[ -z "${NEURAL_PYTHON:-}" ]] && command -v python3.12 >/dev/null 2>&1; then
    python_cmd=python3.12
  fi
  if ! "$python_cmd" -c 'import sys; sys.exit(not ((3, 10) <= sys.version_info[:2] <= (3, 13)))'; then
    echo 'Le parcours Core ML utilise Python 3.10 à 3.13 (3.12 recommandé). Python système trop récent ou introuvable.' >&2
    echo 'Installe Python 3.12 séparément et indique son chemin via NEURAL_PYTHON (voir README-CoreML.md).' >&2
    exit 1
  fi
  # Keep the lightweight preparation environment intact, even on Python 3.14.
  version_tag="$("$python_cmd" -c 'import sys; print(f"py{sys.version_info.major}{sys.version_info.minor}")')"
  venv="$HOME/.cache/moonlight-neural/coreml-venv-$version_tag"
  # CUDA wheels live in a distinct environment; do not alter a running CPU job.
  if [[ "$device" == 0 ]]; then venv="$venv-$torch_channel"; fi
fi
if [[ ! -x "$venv/bin/python" ]] || ! "$venv/bin/python" -m pip --version >/dev/null 2>&1; then
  if ! "$python_cmd" -m venv --clear "$venv"; then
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
  fingerprint="$(sha256sum "$script_dir/requirements-coreml.txt" | cut -d' ' -f1)-torch2.7.0-$torch_channel"
  if [[ ! -f "$venv/.neural-dependencies" || "$(cat "$venv/.neural-dependencies")" != "$fingerprint" ]]; then
    echo "Première installation des dépendances PyTorch ($torch_channel ; connexion Internet et espace disque requis)."
    "$py" -m pip install --upgrade pip
    "$py" -m pip install --index-url "https://download.pytorch.org/whl/$torch_channel" 'torch==2.7.0' 'torchvision==0.22.0'
    "$py" -m pip install -r "$script_dir/requirements-coreml.txt"
    printf '%s\n' "$fingerprint" > "$venv/.neural-dependencies"
  fi
  if [[ "$device" == 0 ]]; then
    if ! "$py" -c 'import torch; assert torch.cuda.is_available() and torch.cuda.device_count() > 0; print("GPU CUDA :", torch.cuda.get_device_name(0))'; then
      echo 'CUDA indisponible dans cet environnement WSL. Vérifie wsl -- nvidia-smi, le pilote NVIDIA Windows et WSL 2. Aucun repli automatique sur CPU.' >&2
      exit 1
    fi
  fi
fi
if $check_cuda; then
  echo 'CUDA OK : aucun entraînement lancé.'
  exit 0
fi
exec "$py" "$script_dir/train_coreml.py" "$@"
