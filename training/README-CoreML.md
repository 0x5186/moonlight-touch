# Moonlight Neural — entraînement local et export Core ML

## Comparaison FP16 / export à poids 8 bits

```bash
bash training/train_wsl.sh --export-only /chemin/vers/best.pt --export-int8 --imgsz 416 --output /chemin/vers/Neural-results-INT8
```

Le mode `--export-int8` est limité à un checkpoint local de confiance. Il ne lance aucun entraînement et convertit une copie temporaire des poids. Le modèle FP16 existant n'est pas touché. Le paquet `Humanoid-INT8.mlpackage` et son ZIP de transfert `Humanoid-INT8-model.zip` sont publiés seulement si le format NMS, la résolution et la présence d'opérations de décompression des poids sont vérifiés. Il s'agit de compression des poids (palettisation chez Ultralytics), et non d'une garantie de calcul entier ou d'accélération. Mesure la latence et la précision sur l'iPhone avec les mêmes images indépendantes, mêmes paramètres et même mode visuel. Conserve une copie de l'ancien paquet pour le réimporter si nécessaire.


Ce parcours entraîne un détecteur mono-classe YOLO11n (par défaut) ou YOLO11m sur tes propres captures annotées, pour l'analyse d'images fixes dans Neural Studio V0.4. Il ne modifie pas les commandes, ne traite pas la partie en direct et n'utilise pas d'images intégrées à ce dépôt.

## 1. Préparer tes annotations

Dans ton logiciel d'annotation, crée une classe unique nommée exactement `humanoid`. Dessine un rectangle autour de chaque silhouette à reconnaître. Ajoute aussi des images sans silhouette (annotations vides) et varie décors, tailles, éclairage et poses. Sépare les sessions de capture entre les trois ensembles pour éviter de tester sur des images presque identiques à celles de l'entraînement.

Exporte en **COCO Object Detection** au format ZIP. Le ZIP doit contenir trois ensembles, chacun avec son propre fichier JSON COCO (par exemple `_annotations.coco.json`) et ses images :

```text
mon-dataset.zip
  train/
    _annotations.coco.json
    image001.jpg
  valid/
    _annotations.coco.json
    image002.jpg
  test/
    _annotations.coco.json
    image003.jpg
```

Le nom `val/` est également accepté à la place de `valid/`. Un ZIP de simples JPEG, même avec des rectangles dessinés dans les pixels, ne suffit pas. Le JSON doit contenir les coordonnées des annotations. Les très petits dépassements dus aux arrondis (au plus 0,02 pixel par bord) sont ramenés au bord de l'image et signalés dans le rapport. Les rectangles réellement hors image sont refusés.

## 2. Installer Ubuntu via WSL (une seule fois)

L'entraînement utilise le CPU par défaut, ou un GPU NVIDIA CUDA avec l'option WSL `--device 0`. L'export Core ML d'Ultralytics se fait sous Linux x86-64 ou macOS, pas sous Windows natif. Sur Windows 11, ouvre PowerShell en administrateur :

```powershell
wsl --install -d Ubuntu
```

Redémarre si demandé, ouvre Ubuntu et termine la création du compte Linux. Dans le terminal Ubuntu :

```bash
sudo apt update && sudo apt install -y python3-venv libgl1 libglib2.0-0
```

Voir [installation WSL](https://learn.microsoft.com/windows/wsl/install) et [export Ultralytics](https://docs.ultralytics.com/modes/export/).

## 3. Récupérer l'outil

Si le dépôt est déjà cloné, ouvre PowerShell dans son dossier :

```powershell
git switch moonlight-neural
git pull
```

Sinon :

```powershell
git clone -b moonlight-neural https://github.com/0x5186/moonlight-touch.git
cd moonlight-touch
```

## 4. Tester le ZIP, puis entraîner

Depuis la racine du dépôt, commence par la vérification des annotations. Une fenêtre permet de sélectionner le ZIP.

```powershell
powershell -NoProfile -File .\training\train_windows.ps1 -PrepareOnly
```

Puis démarre l'entraînement et l'export. Python 3.12 est recommandé pour les dépendances épinglées. Si Ubuntu utilise Python 3.14, installe séparément Python 3.12, depuis Ubuntu, sans remplacer le Python du système :

```bash
python3 -m venv ~/.cache/moonlight-neural/python-bootstrap
~/.cache/moonlight-neural/python-bootstrap/bin/python -m pip install uv
~/.cache/moonlight-neural/python-bootstrap/bin/uv python install 3.12
export NEURAL_PYTHON="$(~/.cache/moonlight-neural/python-bootstrap/bin/uv python find 3.12)"
"$NEURAL_PYTHON" --version
```

[Documentation uv](https://docs.astral.sh/uv/guides/install-python/). Dans ce cas lance ensuite le script depuis **ce même terminal Ubuntu**, par exemple :

```bash
bash training/train_wsl.sh "/mnt/c/Users/TON_NOM/Downloads/mon-dataset.zip" --output /mnt/c/Users/TON_NOM/Downloads/Neural-results
```

Si tu utilises déjà une version compatible de Python dans Ubuntu, tu peux lancer depuis PowerShell comme auparavant :

```powershell
powershell -NoProfile -File .\training\train_windows.ps1
```

Tu peux aussi passer directement le chemin du ZIP via `-Dataset "C:\Users\...\mon-dataset.zip"`. Les paramètres par défaut sont 30 époques, 416 pixels, batch de 4. Tu peux sélectionner `-Model yolo11m.pt` pour comparer les architectures sur images fixes, ou modifier `-Epochs`, `-ImageSize` (multiple de 32, entre 320 et 640), `-Batch`.

### Accélérer l'entraînement avec un GPU NVIDIA (WSL)

Vérifie d'abord, depuis PowerShell :

```powershell
wsl --list --verbose
wsl -- nvidia-smi
```

La distribution doit utiliser WSL 2, et le GPU doit apparaître dans WSL, pas uniquement dans Windows. Installe ou actualise le pilote NVIDIA **Windows** si nécessaire ; n'installe pas de pilote NVIDIA Linux dans WSL. Voir [CUDA sur WSL](https://docs.nvidia.com/cuda/wsl-user-guide/).

Dans Ubuntu, depuis la racine du dépôt, tu peux préparer et tester l'environnement CUDA sans interrompre un entraînement CPU déjà en cours :

```bash
bash training/train_wsl.sh --check-cuda
```

Une fois `CUDA OK` affiché, lance un nouvel entraînement (le ZIP est inchangé) :

```bash
bash training/train_wsl.sh "/mnt/c/Users/TON_NOM/Downloads/mon-dataset.zip" --model yolo11m.pt --group-variants --device 0 --epochs 30 --imgsz 416 --batch 2 --output /mnt/c/Users/TON_NOM/Downloads/Neural-results-M-GPU
```

La première utilisation de `--device 0` installe PyTorch 2.7.0 CUDA 12.6 et les dépendances dans un environnement séparé (téléchargement de plusieurs Gio). Les essais CPU ne sont pas modifiés. Le script contrôle CUDA avant l'entraînement et échoue explicitement s'il n'est pas disponible : aucun repli silencieux sur le CPU. L'évaluation du modèle utilise aussi le GPU ; l'export Core ML reste sur CPU. Sur une carte de 4 Gio de VRAM, commence avec un batch de 2 ; si une erreur CUDA « out of memory » se produit, réessaie avec `--batch 1`. Chaque commande démarre un nouvel essai, elle ne reprend pas un entraînement CPU interrompu. Ne lance pas les deux entraînements simultanément au moment de mesurer la vitesse.

### Reprendre un entraînement interrompu

Arrête d'abord l'ancien processus d'entraînement et vérifie que le fichier `runs/train/weights/last.pt` existe. Utilise le **même ZIP** et les mêmes options de regroupement et de résolution. Attention : ne charge jamais un checkpoint PyTorch inconnu.

```bash
bash training/train_wsl.sh "$DATASET" --resume-from "/chemin/vers/essai/runs/train/weights/last.pt" --group-variants --device 0 --imgsz 416 --batch 2 --output /chemin/vers/Neural-results-M-resume
```

Le script compare le rapport du dataset régénéré à celui de l'essai précédent, sauvegarde les poids et diagnostics d'origine dans `resume-backup`, et demande à Ultralytics de reprendre l'entraînement avec son optimiseur et son calendrier d'origine. Le nombre d'époques prévu vient du checkpoint, non d'une nouvelle option `--epochs`. Ultralytics peut réutiliser le dossier de l'ancien entraînement pour les journaux et les checkpoints ; la sauvegarde existe dans le nouveau dossier avant toute reprise. Le meilleur checkpoint final est copié dans le nouveau dossier, puis le test et l'export Core ML sont exécutés. La reprise CUDA réelle reste à vérifier sur la machine.

### Comparer YOLO11n et YOLO11m

L'option `--model yolo11m.pt` choisit l'architecture medium pour un nouvel entraînement sur des images autorisées. Le choix sans option reste YOLO11n. Le checkpoint nano existant reste intact et chaque essai possède un dossier séparé. YOLO11m est nettement plus lourd : malgré l'export Core ML NMS en FP16 par défaut, sa latence et sa consommation sur iPhone doivent être mesurées sur images fixes.

### Variantes d'une même capture

Les variations de luminosité/saturation sont utiles pour enrichir un dataset autorisé, mais ne doivent pas faire apparaître la même capture dans train et test. Si les variantes ont déjà été réparties entre groupes, l'option WSL `--group-variants` regroupe automatiquement les copies et variantes identifiables (nom source Roboflow ou hash identique). Elle conserve les images et les labels, ne modifie pas le ZIP et privilégie test, puis validation, plutôt que de faire entrer un groupe précédemment réservé à l'évaluation dans l'entraînement.

```bash
bash training/train_wsl.sh "/mnt/c/Users/TON_NOM/Downloads/mon-dataset.zip" --prepare-only --group-variants
```

Le rapport indique les images déplacées. Pour le parcours complet, garde `--group-variants` lors de la validation et de l'entraînement, en retirant seulement `--prepare-only` à l'étape suivante. Si un groupe perd toutes ses images annotées, il faut ajouter des captures originales indépendantes. Les noms et les hashes ne détectent pas toutes les scènes quasi identiques; la séparation des sessions de capture reste nécessaire et les variantes dans le test peuvent surpondérer une scène. Cette option ne désactive pas les validations de classes ou rectangles.

La première exécution installe les dépendances dans un environnement Python isolé dans Ubuntu et télécharge les poids pré-entraînés du modèle choisi. Il faut une connexion Internet, de l'espace disque et de la patience sur CPU. Les scripts ne téléversent pas le dataset et désactivent les intégrations facultatives de journalisation distante.

Si Windows bloque les scripts PowerShell, tu peux lancer directement depuis Ubuntu (adapte les chemins à ton PC) :

```bash
cd /mnt/c/Users/TON_NOM/moonlight-touch
bash training/train_wsl.sh "/mnt/c/Users/TON_NOM/Downloads/mon-dataset.zip" --output training/results
```

Ajoute `--prepare-only` à cette commande pour seulement vérifier le ZIP.

## 5. Récupérer et utiliser le modèle sur iPhone

Chaque exécution crée un dossier unique dans `training/results/` (ignoré par Git). Une exécution complète réussie contient :

- `Humanoid.mlpackage` : détecteur Core ML, avec classe humanoid et NMS intégré. Le validateur reconnaît aussi le remplissage technique documenté d’Ultralytics (79 étiquettes numériques supplémentaires et 80 canaux cohérents), sans supprimer de valeurs ni accepter de classes arbitraires.
- `Humanoid-model.zip` : archive de transfert contenant le paquet Core ML uniquement.
- `runs/train/weights/best.pt` : checkpoint PyTorch, à conserver sur le PC.
- `dataset-report.json`, `test-metrics.json`, `coreml-validation.json` : diagnostics.

Transfère **Humanoid-model.zip** vers Fichiers sur l'iPhone. Décompresse-le, puis sélectionne **Humanoid.mlpackage** via l'import de Neural Studio V0.4. Tu pourras l'évaluer sur des images fixes indépendantes. Pas besoin de recompiler l'IPA si cette version est déjà installée. Les métriques mesurent la détection sur le test fourni, pas la qualité de la visée.

Si seul l'export a échoué et que le checkpoint existe, tu peux réessayer avec ton propre checkpoint de confiance :

```powershell
powershell -NoProfile -File .\training\train_windows.ps1 -ExportOnly "C:\...\best.pt"
```

Garde la même valeur de ImageSize si tu l'avais modifiée.

## État des vérifications

Le convertisseur COCO, les contrôles d'annotations et la correction des arrondis ont des tests sur images synthétiques ; l'orchestration export/ZIP est couverte avec une simulation. Un véritable entraînement, un export Core ML et l'import sur iPhone restent à valider avec ton dataset. Le script contrôle le format du paquet exporté, mais ne garantit ni la qualité du détecteur, ni sa vitesse sur iPhone. Vérifie également les licences des outils, poids et données avant une éventuelle redistribution.
