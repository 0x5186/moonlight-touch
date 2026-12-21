#!/usr/bin/env python3
"""Train a generic humanoid detector for authorized, manually reviewed still images.

This CLI is separate from Moonlight's stream and controls. It expects a COCO ZIP
with one annotated class, humanoid, and exports a Vision-compatible Core ML
package. It does not record, target, or interact with a running game.
"""
from __future__ import annotations

import argparse
import collections
import datetime as dt
import hashlib
import io
import json
import math
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import sys
import tempfile
import zipfile

from PIL import Image

CLASS_NAME = 'humanoid'
MAX_ARCHIVE_BYTES = 2 * 1024**3
MAX_ENTRY_BYTES = 50 * 1024**2
MAX_ENTRIES = 25_000
# COCO exporters may independently round each coordinate and dimension.
# Cap the tolerated error in absolute pixels, not in image proportions.
BOX_ROUNDING_TOLERANCE_PX = 0.02


def require(condition, message):
    if not condition:
        raise ValueError(message)


def safe_members(archive):
    infos = archive.infolist()
    require(len(infos) <= MAX_ENTRIES, 'Archive trop complexe.')
    require(sum(i.file_size for i in infos) <= MAX_ARCHIVE_BYTES, 'Archive décompressée trop volumineuse (2 Gio maximum).')
    names = set()
    for i in infos:
        path = PurePosixPath(i.filename)
        require(not path.is_absolute() and '..' not in path.parts and '\\' not in i.filename and ':' not in i.filename,
                f'Chemin ZIP non autorisé : {i.filename}')
        require(not stat.S_ISLNK(i.external_attr >> 16), f'Lien symbolique refusé : {i.filename}')
        require(i.filename not in names, f'Entrée ZIP dupliquée : {i.filename}')
        require(i.file_size <= MAX_ENTRY_BYTES, f'Fichier trop volumineux : {i.filename}')
        names.add(i.filename)
    return names


def read_json(archive, name):
    try:
        return json.loads(archive.read(name))
    except (KeyError, json.JSONDecodeError) as error:
        raise ValueError(f'Annotations COCO absentes ou invalides : {name}') from error


def source_name(filename):
    return filename.split('.rf.')[0]


def coco_box_to_yolo(box, width, height):
    require(isinstance(box, list) and len(box) == 4 and all(isinstance(v, (int, float)) and math.isfinite(v) for v in box), 'Rectangle COCO invalide.')
    x, y, w, h = box
    eps = BOX_ROUNDING_TOLERANCE_PX + 1e-9
    require(w > 0 and h > 0 and x >= -eps and y >= -eps and x+w <= width+eps and y+h <= height+eps,
            f'Rectangle hors image : {box}, dimensions {width}x{height}')
    left, top = max(x, 0), max(y, 0)
    right, bottom = min(x+w, width), min(y+h, height)
    require(right > left and bottom > top, 'Rectangle vide.')
    return ((left+right)/(2*width), (top+bottom)/(2*height), (right-left)/width, (bottom-top)/height)


def prepare_dataset(zip_path, destination):
    """Convert COCO to a fresh YOLO dataset; never extract unsafe ZIP paths."""
    destination = Path(destination).resolve()
    destination.mkdir(parents=True, exist_ok=False)
    report = {'class': CLASS_NAME, 'splits': {}, 'warnings': []}
    image_hashes = {}
    source_names = {}
    recording_splits = collections.defaultdict(set)
    with zipfile.ZipFile(zip_path) as archive:
        members = safe_members(archive)
        # Roboflow uses valid; accept val too, but do not silently merge both.
        valid_splits = [s for s in ('valid', 'val') if f'{s}/_annotations.coco.json' in members]
        require(len(valid_splits) == 1, 'Le ZIP doit contenir exactement un dossier valid (ou val).')
        for original, split in [('train', 'train'), (valid_splits[0], 'val'), ('test', 'test')]:
            data = read_json(archive, f'{original}/_annotations.coco.json')
            require(isinstance(data, dict) and all(isinstance(data.get(k), list) for k in ('images', 'annotations', 'categories')), f'Structure COCO incorrecte dans {original}.')
            categories = {c['id']: str(c['name']).strip().casefold() for c in data['categories']}
            allowed = {i for i, name in categories.items() if name == CLASS_NAME}
            require(allowed, f'Classe {CLASS_NAME!r} absente de {original}. Annote les humanoïdes avec ce nom dans ton propre dataset.')
            images = {im['id']: im for im in data['images']}
            require(images and len(images) == len(data['images']), f'Images absentes ou identifiants dupliqués dans {original}.')
            annotations = collections.defaultdict(list)
            seen_anns = set()
            for ann in data['annotations']:
                require(ann['id'] not in seen_anns, 'Identifiant d’annotation dupliqué.')
                seen_anns.add(ann['id'])
                require(ann['image_id'] in images, 'Annotation orpheline.')
                require(ann['category_id'] in allowed, f'Classe annotée différente de {CLASS_NAME!r} : {categories.get(ann["category_id"], "inconnue")}. Utilise un dataset mono-classe de tes propres images autorisées.')
                require(not ann.get('iscrowd', 0), 'Les annotations de foule (iscrowd) ne sont pas prises en charge.')
                annotations[ann['image_id']].append(ann)
            require(sum(len(v) for v in annotations.values()) > 0, f'Aucune annotation positive dans {original}.')
            image_dir = destination / 'images' / split
            label_dir = destination / 'labels' / split
            image_dir.mkdir(parents=True)
            label_dir.mkdir(parents=True)
            seen_files = set()
            box_count, negatives, clipped_count = 0, 0, 0
            for index, (image_id, im) in enumerate(images.items()):
                name = im['file_name']
                require(isinstance(name, str) and PurePosixPath(name).name == name and '\\' not in name and ':' not in name and name not in seen_files,
                        f'Nom d’image invalide ou dupliqué : {name}')
                seen_files.add(name)
                member = f'{original}/{name}'
                require(member in members, f'Image manquante : {member}')
                raw = archive.read(member)
                digest = hashlib.sha256(raw).hexdigest()
                if digest in image_hashes and image_hashes[digest] != split:
                    raise ValueError(f'Image identique présente dans plusieurs groupes : {name}. Sépare les sessions avant l’export.')
                image_hashes[digest] = split
                source = source_name(name)
                if source in source_names and source_names[source] != split:
                    raise ValueError(f'Variantes d’une même image dans plusieurs groupes : {source}.')
                source_names[source] = split
                recording = re.fullmatch(r'(.*)_mp4-\d+_jpg', source)
                if recording:
                    recording_splits[recording.group(1)].add(split)
                with Image.open(io.BytesIO(raw)) as image:
                    require(image.format in ('JPEG', 'PNG'), f'Format non JPEG/PNG : {name}')
                    width, height = image.size
                    require(width > 0 and height > 0 and width * height <= 25_000_000, f'Image trop grande : {name}')
                    require((width, height) == (im['width'], im['height']), f'Dimensions COCO incohérentes : {name}')
                    image.verify()
                    ext = '.jpg' if image.format == 'JPEG' else '.png'
                # Generated filenames avoid path/extension collisions; original
                # unmodified pixels and matching boxes are kept together.
                stem = f'{index:06d}'
                rows = []
                for ann in annotations[image_id]:
                    normal = coco_box_to_yolo(ann['bbox'], width, height)
                    x, y, w, h = ann['bbox']
                    if x < 0 or y < 0 or x+w > width or y+h > height:
                        clipped_count += 1
                    rows.append('0 ' + ' '.join(f'{v:.9f}' for v in normal))
                if not rows:
                    negatives += 1
                box_count += len(rows)
                (image_dir / (stem + ext)).write_bytes(raw)
                (label_dir / (stem + '.txt')).write_text('\n'.join(rows) + ('\n' if rows else ''), encoding='utf-8')
            report['splits'][split] = {'images': len(images), 'boxes': box_count, 'negative_images': negatives}
            if clipped_count:
                report['splits'][split]['rounding_clipped_boxes'] = clipped_count
                report['warnings'].append(f'{split}: {clipped_count} rectangle(s) légèrement hors image, corrigé(s) dans la tolérance de {BOX_ROUNDING_TOLERANCE_PX} pixel.')
            if not negatives:
                report['warnings'].append(f'{split}: aucune image sans humanoïde annoté.')
            if split != 'train' and len(images) < 20:
                report['warnings'].append(f'{split}: moins de 20 images; résultat très incertain.')
        for recording, splits in recording_splits.items():
            if len(splits) > 1:
                report['warnings'].append(f'Un nom de vidéo source apparaît dans plusieurs groupes ({recording}); le test risque de mesurer des images trop similaires.')
    # JSON is a valid YAML subset; avoid platform-dependent path quoting.
    yaml = destination/'data.yaml'
    yaml.write_text(json.dumps({'path': destination.as_posix(), 'train': 'images/train', 'val': 'images/val', 'test': 'images/test', 'names': [CLASS_NAME]}, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    (destination/'dataset-report.json').write_text(json.dumps(report, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    return yaml, report


def model_steps(spec):
    yield spec
    kind = spec.WhichOneof('Type')
    if kind == 'pipeline':
        for child in spec.pipeline.models:
            yield from model_steps(child)
    elif kind in ('pipelineClassifier', 'pipelineRegressor'):
        for child in getattr(spec, kind).pipeline.models:
            yield from model_steps(child)


def verify_coreml(package):
    """Check exported metadata without requiring an Apple runtime on Linux."""
    import coremltools as ct
    spec = ct.models.MLModel(str(package), skip_model_load=True).get_spec()
    require(any(i.type.WhichOneof('Type') == 'imageType' for i in spec.description.input), 'Le modèle Core ML ne possède pas d’entrée image.')
    outputs = {o.name for o in spec.description.output}
    require({'confidence', 'coordinates'} <= outputs, 'Sorties Core ML incompatibles : confidence/coordinates absentes.')
    nms = [s.nonMaximumSuppression for s in model_steps(spec) if s.WhichOneof('Type') == 'nonMaximumSuppression']
    require(nms, 'Étape de détection NMS absente du paquet Core ML.')
    require(any(list(stage.stringClassLabels.vector) == [CLASS_NAME] for stage in nms), 'La classe humanoid est absente du modèle Core ML.')
    return {'image_input': True, 'outputs': sorted(outputs), 'nms': True, 'class': CLASS_NAME,
            'note': 'Vérification du format uniquement; Neural Studio doit encore compiler et tester le modèle.'}


def local_ultralytics(output):
    # Use isolated settings and disable optional external experiment loggers.
    os.environ["YOLO_CONFIG_DIR"] = str(output / ".ultralytics")
    os.environ["WANDB_MODE"] = "disabled"
    from ultralytics import YOLO, settings
    settings.update({key: False for key in ("sync", "hub", "wandb", "comet", "clearml", "dvc", "mlflow", "neptune", "raytune", "tensorboard") if key in settings})
    return YOLO


def export_detector(checkpoint, output, imgsz):
    YOLO = local_ultralytics(output)
    checkpoint = Path(checkpoint).resolve()
    require(checkpoint.is_file(), f'Checkpoint manquant : {checkpoint}')
    require(not (output/'Humanoid.mlpackage').exists(), 'Un modèle existe déjà dans ce dossier.')
    detector = YOLO(str(checkpoint))
    names = detector.names
    require((list(names.values()) if isinstance(names, dict) else list(names)) == [CLASS_NAME], 'Le checkpoint ne correspond pas à la classe humanoid.')
    exported = Path(detector.export(format='coreml', nms=True, imgsz=imgsz, batch=1, device='cpu')).resolve()
    require(exported.is_dir() and exported.suffix == '.mlpackage', f'Export Core ML inattendu : {exported}')
    validation = verify_coreml(exported)
    require(sum(p.stat().st_size for p in exported.rglob('*') if p.is_file()) <= 150*1024**2, 'Le paquet dépasse la limite de 150 Mio de Neural Studio.')
    package = output/'Humanoid.mlpackage'
    pending = output/'Humanoid.pending.mlpackage'
    try:
        shutil.copytree(exported, pending)
        pending.rename(package)
    except OSError:
        shutil.rmtree(pending, ignore_errors=True)
        raise
    (output/'coreml-validation.json').write_text(json.dumps(validation, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    transfer = shutil.make_archive(str(output/'Humanoid-model'), 'zip', root_dir=output, base_dir=package.name)
    print(f'\nModèle : {package}\nArchive de transfert vers Fichiers : {transfer}', flush=True)


def train_detector(yaml, output, args, data_report):
    YOLO = local_ultralytics(output)
    import torch
    torch.set_num_threads(max(1, min(4, os.cpu_count() or 1)))
    os.chdir(output)  # downloaded initial weights stay in the ignored run folder
    model = YOLO('yolo11n.pt')
    model.train(data=str(yaml), epochs=args.epochs, imgsz=args.imgsz, batch=args.batch, device='cpu', workers=0,
                project=str(output/'runs'), name='train', exist_ok=False, seed=42, deterministic=True, patience=10)
    best = output/'runs'/'train'/'weights'/'best.pt'
    require(best.is_file(), 'Entraînement terminé sans checkpoint best.pt.')
    print(f'Checkpoint conservé : {best}', flush=True)
    trained = YOLO(str(best))
    metrics = trained.val(data=str(yaml), split='test', imgsz=args.imgsz, batch=args.batch, device='cpu', workers=0,
                          project=str(output/'runs'), name='test', exist_ok=False, plots=False)
    report = {'test_images': data_report['splits']['test']['images'], 'test_boxes': data_report['splits']['test']['boxes'],
              'map50': float(metrics.box.map50), 'map50_95': float(metrics.box.map),
              'warning': 'Résultats sur le jeu de test fourni; vérifier aussi de nouvelles sessions indépendantes.'}
    (output/'test-metrics.json').write_text(json.dumps(report, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    print(json.dumps(report,ensure_ascii=False,indent=2), flush=True)
    export_detector(best, output, args.imgsz)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('dataset', nargs='?', help='ZIP COCO mono-classe humanoid')
    parser.add_argument('--output', type=Path, default=Path(__file__).resolve().parent/'results', help='Dossier parent des essais')
    parser.add_argument('--epochs', type=int, default=30)
    parser.add_argument('--imgsz', type=int, default=416)
    parser.add_argument('--batch', type=int, default=4)
    parser.add_argument('--prepare-only', action='store_true', help='Valider et convertir sans installer ou exécuter YOLO')
    parser.add_argument('--export-only', type=Path, help='Réexporter un best.pt local produit par cette procédure (fichier de confiance uniquement)')
    args = parser.parse_args()
    if args.export_only and (args.dataset or args.prepare_only):
        parser.error('--export-only ne doit pas être combiné avec le dataset ou --prepare-only')
    if not args.export_only and not args.dataset:
        parser.error('Indique le ZIP COCO')
    if not 1 <= args.epochs <= 500 or not 1 <= args.batch <= 32 or args.imgsz < 320 or args.imgsz > 640 or args.imgsz%32:
        parser.error('epochs 1–500; batch 1–32; imgsz multiple de 32 entre 320 et 640')
    # Windows is deliberately supported via x86-64 WSL, not native export.
    if not args.prepare_only and (sys.platform == 'win32' or (sys.platform.startswith('linux') and os.uname().machine not in ('x86_64','amd64'))):
        parser.error('Export Core ML : utilise Ubuntu x86-64 via WSL, ou macOS.')
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=True)
    output = Path(tempfile.mkdtemp(prefix=dt.datetime.now().strftime('%Y%m%d-%H%M%S-'), dir=root))
    print(f'\nDossier de cet essai : {output}', flush=True)
    try:
        if args.export_only:
            export_detector(args.export_only, output, args.imgsz)
        elif args.prepare_only:
            yaml, report = prepare_dataset(Path(args.dataset).resolve(), output/'dataset')
            print(json.dumps(report, ensure_ascii=False, indent=2), flush=True)
            print(f'Dataset converti : {yaml}', flush=True)
        else:
            source = Path(args.dataset).resolve()
            with tempfile.TemporaryDirectory(prefix='neural-coco-') as tmp:
                yaml, report = prepare_dataset(source, Path(tmp)/'dataset')
                (output/'dataset-report.json').write_text(json.dumps(report, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
                print(json.dumps(report, ensure_ascii=False, indent=2), flush=True)
                train_detector(yaml, output, args, report)
    except (ValueError, KeyError, TypeError, OSError, zipfile.BadZipFile) as error:
        print(f'Erreur : {error}\nVoir le dossier : {output}', file=sys.stderr)
        return 1
    except Exception as error:
        print(f'Entraînement/export interrompu : {error}\nLes checkpoints éventuels restent dans {output}.', file=sys.stderr)
        raise
    return 0

if __name__ == '__main__':
    raise SystemExit(main())
