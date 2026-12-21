# Moonlight Neural — entraînement local et export Core ML

Ce parcours entraîne un petit détecteur mono-classe YOLO11n sur tes propres captures annotées, pour l'analyse d'images fixes dans Neural Studio V0.4. Il ne modifie pas les commandes, ne traite pas la partie en direct et n'utilise pas d'images intégrées à ce dépôt.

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

Le nom `val/` est également accepté à la place de `valid/`. Un ZIP de simples JPEG, même avec des rectangles dessinés dans les pixels, ne suffit pas. Le JSON doit contenir les coordonnées des annotations.

## 2. Installer Ubuntu via WSL (une seule fois)

L'entraînement utilise le CPU par défaut. L'export Core ML d'Ultralytics se fait sous Linux x86-64 ou macOS, pas sous Windows natif. Sur Windows 11, ouvre PowerShell en administrateur :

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

Puis démarre l'entraînement et l'export :

```powershell
powershell -NoProfile -File .\training\train_windows.ps1
```

Tu peux aussi passer directement le chemin du ZIP via `-Dataset "C:\Users\...\mon-dataset.zip"`. Les paramètres par défaut sont 30 époques, 416 pixels, batch de 4. Tu peux modifier `-Epochs`, `-ImageSize` (multiple de 32, entre 320 et 640), `-Batch`.

La première exécution installe les dépendances dans un environnement Python isolé dans Ubuntu et télécharge les poids pré-entraînés YOLO11n. Il faut une connexion Internet, de l'espace disque et de la patience sur CPU. Les scripts ne téléversent pas le dataset et désactivent les intégrations facultatives de journalisation distante.

Si Windows bloque les scripts PowerShell, tu peux lancer directement depuis Ubuntu (adapte les chemins à ton PC) :

```bash
cd /mnt/c/Users/TON_NOM/moonlight-touch
bash training/train_wsl.sh "/mnt/c/Users/TON_NOM/Downloads/mon-dataset.zip" --output training/results
```

Ajoute `--prepare-only` à cette commande pour seulement vérifier le ZIP.

## 5. Récupérer et utiliser le modèle sur iPhone

Chaque exécution crée un dossier unique dans `training/results/` (ignoré par Git). Une exécution complète réussie contient :

- `Humanoid.mlpackage` : détecteur Core ML, avec classe humanoid et NMS intégré.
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

Le convertisseur COCO et les contrôles d'annotations ont des tests sur images synthétiques ; l'orchestration export/ZIP est couverte avec une simulation. Un véritable entraînement, un export Core ML et l'import sur iPhone restent à valider avec ton dataset. Le script contrôle le format du paquet exporté, mais ne garantit ni la qualité du détecteur, ni sa vitesse sur iPhone. Vérifie également les licences des outils, poids et données avant une éventuelle redistribution.
