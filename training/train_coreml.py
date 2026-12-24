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
TRAIN_MODELS = ('yolo11n.pt', 'yolo11m.pt')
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


def regroup_converted_images(records, destination):
    """Keep connected source-name / byte-identical groups in a single split.

    Prefer preserving the original holdout: test > val > train. All images and
    labels survive; no originally held-out group can be moved into training.
    """
    parent = list(range(len(records)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    seen = {}
    for i, record in enumerate(records):
        for key in (('source', record['source']), ('hash', record['digest'])):
            if key in seen:
                parent[find(i)] = find(seen[key])
            else:
                seen[key] = i
    groups = collections.defaultdict(list)
    for i, record in enumerate(records):
        groups[find(i)].append(record)
    priorities = {'train': 0, 'val': 1, 'test': 2}
    moved = collections.Counter()
    conflicted = 0
    for group in groups.values():
        splits = {r['split'] for r in group}
        if len(splits) == 1:
            continue
        conflicted += 1
        target = max(splits, key=priorities.get)
        for record in group:
            old = record['split']
            if old == target:
                continue
            image_path, label_path = record['image_path'], record['label_path']
            # Names are generated internally. Prefix with the old split to
            # avoid clashes with existing images or moves from other splits.
            stem = f"group-{old}-{image_path.stem}"
            new_image = destination / 'images' / target / (stem + image_path.suffix)
            new_label = destination / 'labels' / target / (stem + '.txt')
            require(not new_image.exists() and not new_label.exists(), 'Collision pendant le regroupement.')
            image_path.rename(new_image)
            label_path.rename(new_label)
            record.update(split=target, image_path=new_image, label_path=new_label)
            moved[f'{old}->{target}'] += 1
    return {'conflicting_groups': conflicted, 'images_moved': sum(moved.values()), 'moves': dict(moved),
            'rule': 'test > val > train (préserve les groupes initialement réservés à l’évaluation)'}


def prepare_dataset(zip_path, destination, *, group_variants=False):
    """Convert COCO to a fresh YOLO dataset; never extract unsafe ZIP paths."""
    destination = Path(destination).resolve()
    destination.mkdir(parents=True, exist_ok=False)
    report = {'class': CLASS_NAME, 'splits': {}, 'warnings': []}
    image_hashes = {}
    source_names = {}
    recording_splits = collections.defaultdict(set)
    records = []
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
            for index, (image_id, im) in enumerate(images.items()):
                name = im['file_name']
                require(isinstance(name, str) and PurePosixPath(name).name == name and '\\' not in name and ':' not in name and name not in seen_files,
                        f'Nom d’image invalide ou dupliqué : {name}')
                seen_files.add(name)
                member = f'{original}/{name}'
                require(member in members, f'Image manquante : {member}')
                raw = archive.read(member)
                digest = hashlib.sha256(raw).hexdigest()
                if not group_variants and digest in image_hashes and image_hashes[digest] != split:
                    raise ValueError(f'Image identique présente dans plusieurs groupes : {name}. Sépare les sessions avant l’export.')
                image_hashes[digest] = split
                source = source_name(name)
                if not group_variants and source in source_names and source_names[source] != split:
                    raise ValueError(f'Variantes d’une même image dans plusieurs groupes : {source}.')
                source_names[source] = split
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
                clipped_count = 0
                for ann in annotations[image_id]:
                    normal = coco_box_to_yolo(ann['bbox'], width, height)
                    x, y, w, h = ann['bbox']
                    if x < 0 or y < 0 or x+w > width or y+h > height:
                        clipped_count += 1
                    rows.append('0 ' + ' '.join(f'{v:.9f}' for v in normal))
                image_path, label_path = image_dir / (stem + ext), label_dir / (stem + '.txt')
                image_path.write_bytes(raw)
                label_path.write_text('\n'.join(rows) + ('\n' if rows else ''), encoding='utf-8')
                records.append({'split': split, 'source': source, 'digest': digest,
                                'image_path': image_path, 'label_path': label_path,
                                'boxes': len(rows), 'clipped': clipped_count})
    if group_variants:
        report['regrouping'] = regroup_converted_images(records, destination)
        report['warnings'].append('Les variantes sont gardées dans un seul groupe identifié par nom source ou contenu identique. Ce regroupement ne détecte pas toutes les images visuellement similaires; vérifie les sessions de capture. Des variantes dans le test peuvent surpondérer une scène.')
    for record in records:
        recording = re.fullmatch(r'(.*)_mp4-\d+_jpg', record['source'])
        if recording:
            recording_splits[recording.group(1)].add(record['split'])
    for split in ('train', 'val', 'test'):
        subset = [r for r in records if r['split'] == split]
        box_count = sum(r['boxes'] for r in subset)
        require(subset and box_count, f'{split}: aucune image annotée positive après conversion. Ajoute des captures originales indépendantes à ce groupe.')
        negatives = sum(not r['boxes'] for r in subset)
        clipped_count = sum(r['clipped'] for r in subset)
        report['splits'][split] = {'images': len(subset), 'boxes': box_count, 'negative_images': negatives}
        if clipped_count:
            report['splits'][split]['rounding_clipped_boxes'] = clipped_count
            report['warnings'].append(f'{split}: {clipped_count} rectangle(s) légèrement hors image, corrigé(s) dans la tolérance de {BOX_ROUNDING_TOLERANCE_PX} pixel.')
        if not negatives:
            report['warnings'].append(f'{split}: aucune image sans humanoïde annoté.')
        if split != 'train' and len(subset) < 20:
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


def coreml_compression_ops(spec):
    """Count serialized weight-decompression operators, including pipeline stages."""
    kinds = collections.Counter()
    def visit(block):
        for op in block.operations:
            if op.type in ('constexpr_lut_to_dense', 'constexpr_affine_dequantize', 'constexpr_blockwise_shift_scale'):
                kinds[op.type] += 1
            for child in op.blocks:
                visit(child)
    for stage in model_steps(spec):
        if stage.WhichOneof('Type') == 'mlProgram':
            for function in stage.mlProgram.functions.values():
                for block in function.block_specializations.values():
                    visit(block)
    return dict(kinds)


def coreml_confidence_width(features, name):
    """Return a fixed confidence-channel dimension, including shape ranges."""
    feature = next((f for f in features if f.name == name), None)
    if feature is None or feature.type.WhichOneof('Type') != 'multiArrayType':
        return None
    array = feature.type.multiArrayType
    if array.shape and array.shape[-1] > 0:
        return int(array.shape[-1])
    ranges = array.shapeRange.sizeRanges
    if ranges and ranges[-1].lowerBound == ranges[-1].upperBound > 0:
        return int(ranges[-1].lowerBound)
    return None


def verify_coreml_labels(nms_spec):
    stage = nms_spec.nonMaximumSuppression
    labels = list(stage.stringClassLabels.vector)
    require(not stage.int64ClassLabels.vector, 'Les classes NMS numériques ne sont pas prises en charge.')
    if labels == [CLASS_NAME]:
        return 0
    # Ultralytics pads MLProgram class scores with zeros to a multiple of 80
    # and labels those placeholder channels with their numeric indices.
    # https://github.com/ultralytics/ultralytics/issues/22309
    expected = [CLASS_NAME] + [str(i) for i in range(1, 80)]
    require(labels == expected, 'Liste des classes Core ML incompatible avec le détecteur humanoid.')
    require(coreml_confidence_width(nms_spec.description.input, stage.confidenceInputFeatureName) == 80
            and coreml_confidence_width(nms_spec.description.output, stage.confidenceOutputFeatureName) == 80,
            'Remplissage Core ML incohérent : 80 colonnes de confiance attendues.')
    return 79


def verify_coreml(package):
    """Check exported metadata without requiring an Apple runtime on Linux."""
    import coremltools as ct
    spec = ct.models.MLModel(str(package), skip_model_load=True).get_spec()
    image = next((i.type.imageType for i in spec.description.input if i.type.WhichOneof('Type') == 'imageType'), None)
    require(image is not None, 'Le modèle Core ML ne possède pas d’entrée image.')
    outputs = {o.name for o in spec.description.output}
    require({'confidence', 'coordinates'} <= outputs, 'Sorties Core ML incompatibles : confidence/coordinates absentes.')
    nms = [s for s in model_steps(spec) if s.WhichOneof('Type') == 'nonMaximumSuppression']
    require(len(nms) == 1, 'Une seule étape de détection NMS est attendue dans le paquet Core ML.')
    padding = verify_coreml_labels(nms[0])
    if padding:
        require(coreml_confidence_width(spec.description.output, 'confidence') == 80, 'Sortie confidence du pipeline incohérente avec le remplissage.')
    return {'image_input': True, 'outputs': sorted(outputs), 'nms': True, 'class': CLASS_NAME, 'padding_labels': padding,
            'image_size': [image.width, image.height], 'compression_ops': coreml_compression_ops(spec),
            'note': 'Vérification du format uniquement; Neural Studio doit encore compiler et tester le modèle.'}


def local_ultralytics(output):
    # Use isolated settings and disable optional external experiment loggers.
    os.environ["YOLO_CONFIG_DIR"] = str(output / ".ultralytics")
    os.environ["WANDB_MODE"] = "disabled"
    from ultralytics import YOLO, settings
    settings.update({key: False for key in ("sync", "hub", "wandb", "comet", "clearml", "dvc", "mlflow", "neptune", "raytune", "tensorboard") if key in settings})
    return YOLO


def export_detector(checkpoint, output, imgsz, int8=False):
    checkpoint = Path(checkpoint).resolve()
    require(checkpoint.is_file(), f'Checkpoint manquant : {checkpoint}')
    if int8:
        # Ultralytics writes the export alongside the checkpoint. Work on a
        # private copy so neither the original checkpoint nor its FP16 export
        # can be overwritten, even if conversion fails.
        with tempfile.TemporaryDirectory(prefix='neural-int8-', dir=output) as tmp:
            copy = Path(tmp)/'best.pt'
            shutil.copy2(checkpoint, copy)
            return export_detector_package(copy, output, imgsz, int8=True)
    return export_detector_package(checkpoint, output, imgsz, int8=False)


def export_detector_package(checkpoint, output, imgsz, int8):
    YOLO = local_ultralytics(output)
    stem = 'Humanoid-INT8' if int8 else 'Humanoid'
    package = output/f'{stem}.mlpackage'
    pending = output/f'{stem}.pending.mlpackage'
    require(not package.exists() and not pending.exists(), 'Un modèle existe déjà dans ce dossier.')
    detector = YOLO(str(checkpoint))
    names = detector.names
    require((list(names.values()) if isinstance(names, dict) else list(names)) == [CLASS_NAME], 'Le checkpoint ne correspond pas à la classe humanoid.')
    export_args = dict(format='coreml', nms=True, imgsz=imgsz, batch=1, device='cpu')
    # Ultralytics Core ML int8 is weight compression, usually 8-bit palettes;
    # it is not a promise of integer activation compute or lower latency.
    if int8:
        export_args['int8'] = True
    exported = Path(detector.export(**export_args)).resolve()
    require(exported.is_dir() and exported.suffix == '.mlpackage', f'Export Core ML inattendu : {exported}')
    validation = verify_coreml(exported)
    size_bytes = sum(p.stat().st_size for p in exported.rglob('*') if p.is_file())
    require(size_bytes <= 150*1024**2, 'Le paquet dépasse la limite de 150 Mio de Neural Studio.')
    if int8:
        require(validation.get('image_size') == [imgsz, imgsz], 'La résolution du modèle compressé ne correspond pas à la demande.')
        require(bool(validation.get('compression_ops')), 'Aucune compression de poids détectée : export INT8 refusé.')
    validation.update({'requested_export': 'int8_weights' if int8 else 'default_fp16', 'package_bytes': size_bytes,
                       'note': 'Format vérifié seulement : précision et vitesse non mesurées sur iPhone.'})
    try:
        shutil.copytree(exported, pending)
        pending.rename(package)
    except OSError:
        shutil.rmtree(pending, ignore_errors=True)
        raise
    (output/'coreml-validation.json').write_text(json.dumps(validation, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    transfer = shutil.make_archive(str(output/f'{stem}-model'), 'zip', root_dir=output, base_dir=package.name)
    print(f'\nModèle : {package}\nArchive de transfert vers Fichiers : {transfer}', flush=True)


def backup_resume_checkpoint(checkpoint, output, data_report):
    """Preserve the interrupted run before letting Ultralytics resume it."""
    checkpoint = Path(checkpoint).resolve()
    require(checkpoint.name == 'last.pt' and checkpoint.is_file() and checkpoint.stat().st_size > 0,
            'La reprise nécessite le last.pt local et non vide de ton propre entraînement.')
    require(checkpoint.parent.name == 'weights', 'Choisis le last.pt dans le dossier weights de cet essai.')
    run = checkpoint.parent.parent
    previous_report = run.parent.parent/'dataset-report.json'
    require(previous_report.is_file(), 'Rapport du dataset précédent introuvable ; utilise un checkpoint créé par cet outil.')
    require(json.loads(previous_report.read_text(encoding='utf-8')) == data_report,
            'Le rapport du dataset ne correspond pas à celui de l’essai précédent. Utilise le même ZIP et les mêmes options de regroupement.')
    backup = output/'resume-backup'
    backup.mkdir(exist_ok=False)
    for source in (checkpoint, checkpoint.parent/'best.pt', run/'args.yaml', run/'results.csv', previous_report):
        if source.is_file():
            shutil.copy2(source, backup/source.name)
    print(f'Sauvegarde de l’essai précédent : {backup}', flush=True)
    return backup/'last.pt'

def train_detector(yaml, output, args, data_report):
    YOLO = local_ultralytics(output)
    import torch
    torch.set_num_threads(max(1, min(4, os.cpu_count() or 1)))
    if args.device == '0':
        require(torch.cuda.is_available() and torch.cuda.device_count() > 0,
                'CUDA indisponible ; vérifie le GPU NVIDIA dans WSL et utilise train_wsl.sh --device 0.')
        print(f'Entraînement GPU : {torch.cuda.get_device_name(0)}', flush=True)
    else:
        print('Entraînement CPU', flush=True)
    os.chdir(output)  # downloaded initial weights stay in the ignored run folder
    model_label = args.model
    if args.resume_from:
        backup = backup_resume_checkpoint(args.resume_from, output, data_report)
        # Only load a local checkpoint from the user's interrupted run.
        model = YOLO(str(backup))
        ckpt = model.ckpt or {}
        completed_epoch = ckpt.get('epoch')
        saved_args = ckpt.get('train_args') or {}
        total_epochs = int(saved_args.get('epochs', 0))
        require(isinstance(completed_epoch, int) and 0 <= completed_epoch < total_epochs-1 and ckpt.get('optimizer') is not None,
                'Checkpoint déjà terminé ou incomplet : la reprise exacte de l’optimiseur n’est pas possible.')
        names = model.names
        require((list(names.values()) if isinstance(names, dict) else list(names)) == [CLASS_NAME],
                'Le checkpoint ne correspond pas à la classe humanoid.')
        require(int(saved_args.get('imgsz', 0)) == args.imgsz,
                'Utilise la même résolution --imgsz que lors de l’entraînement initial.')
        model_label = Path(str(saved_args.get('model', 'last.pt'))).name
        print(f'Reprise de l’epoch {completed_epoch+2}/{total_epochs} (état optimiseur conservé)', flush=True)
        # The old temporary data path may no longer exist. Ultralytics resume
        # keeps the saved schedule and can update the data/device/batch paths.
        model.train(resume=True, data=str(yaml), imgsz=args.imgsz, batch=args.batch, device=args.device)
        trainer_best = Path(model.trainer.best)
        previous_best = backup.parent/'best.pt'
        best = trainer_best if trainer_best.is_file() else previous_best
        require(best.is_file(), 'Reprise terminée sans best.pt exploitable.')
        # Make the newly created results folder self-contained for export.
        resumed_best = output/'runs'/'train'/'weights'/'best.pt'
        resumed_best.parent.mkdir(parents=True, exist_ok=True)
        if best.resolve() != resumed_best.resolve():
            shutil.copy2(best, resumed_best)
        best = resumed_best
    else:
        print(f'Modèle initial : {args.model}', flush=True)
        model = YOLO(args.model)
        model.train(data=str(yaml), epochs=args.epochs, imgsz=args.imgsz, batch=args.batch, device=args.device, workers=0,
                    project=str(output/'runs'), name='train', exist_ok=False, seed=42, deterministic=True, patience=10)
        best = output/'runs'/'train'/'weights'/'best.pt'
    require(best.is_file(), 'Entraînement terminé sans checkpoint best.pt.')
    print(f'Checkpoint conservé : {best}', flush=True)
    trained = YOLO(str(best))
    metrics = trained.val(data=str(yaml), split='test', imgsz=args.imgsz, batch=args.batch, device=args.device, workers=0,
                          project=str(output/'runs'), name='test', exist_ok=False, plots=False)
    report = {'model': model_label, 'device': args.device, 'test_images': data_report['splits']['test']['images'], 'test_boxes': data_report['splits']['test']['boxes'],
              'map50': float(metrics.box.map50), 'map50_95': float(metrics.box.map),
              'warning': 'Résultats sur le jeu de test fourni; vérifier aussi de nouvelles sessions indépendantes.'}
    (output/'test-metrics.json').write_text(json.dumps(report, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    print(json.dumps(report,ensure_ascii=False,indent=2), flush=True)
    # The export path always uses CPU. Release GPU training/validation objects first.
    del trained, model
    if args.device == '0':
        torch.cuda.empty_cache()
    export_detector(best, output, args.imgsz)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('dataset', nargs='?', help='ZIP COCO mono-classe humanoid')
    parser.add_argument('--output', type=Path, default=Path(__file__).resolve().parent/'results', help='Dossier parent des essais')
    parser.add_argument('--model', choices=TRAIN_MODELS, help='Architecture initiale pour les images fixes (par défaut : yolo11n.pt)')
    parser.add_argument('--device', choices=('cpu', '0'), default='cpu', help='Périphérique d’entraînement : cpu (défaut) ou 0 (GPU NVIDIA CUDA)')
    parser.add_argument('--epochs', type=int, default=30)
    parser.add_argument('--imgsz', type=int, default=416)
    parser.add_argument('--batch', type=int, default=4)
    parser.add_argument('--prepare-only', action='store_true', help='Valider et convertir sans installer ou exécuter YOLO')
    parser.add_argument('--group-variants', action='store_true', help='Regrouper les variantes d’une source dans le même split, sans modifier le ZIP; préserve les images de test.')
    parser.add_argument('--export-only', type=Path, help='Réexporter un best.pt local produit par cette procédure (fichier de confiance uniquement)')
    parser.add_argument('--export-int8', action='store_true', help='Avec --export-only : produire un paquet Core ML à poids compressés sur 8 bits, séparé du FP16.')
    parser.add_argument('--resume-from', type=Path, help='Reprendre un last.pt local de confiance créé par cette procédure ; même ZIP et même regroupement')
    args = parser.parse_args()
    if args.export_int8 and not args.export_only:
        parser.error('--export-int8 nécessite --export-only avec un checkpoint local de confiance.')
    if args.resume_from and (args.export_only or args.prepare_only or args.model or not args.dataset):
        parser.error('--resume-from exige le même dataset ZIP, sans --model, --export-only ni --prepare-only')
    if args.export_only and (args.dataset or args.prepare_only or args.group_variants or args.model):
        parser.error('--export-only ne doit pas être combiné avec le dataset, --prepare-only, --group-variants ou --model')
    if args.device == '0' and (args.prepare_only or args.export_only):
        parser.error('--device 0 sert uniquement à l’entraînement ; préparation et export utilisent le CPU')
    args.model = args.model or TRAIN_MODELS[0]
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
            if args.export_int8:
                export_detector(args.export_only, output, args.imgsz, int8=True)
            else:
                export_detector(args.export_only, output, args.imgsz)
        elif args.prepare_only:
            yaml, report = prepare_dataset(Path(args.dataset).resolve(), output/'dataset', group_variants=args.group_variants)
            print(json.dumps(report, ensure_ascii=False, indent=2), flush=True)
            print(f'Dataset converti : {yaml}', flush=True)
        else:
            source = Path(args.dataset).resolve()
            with tempfile.TemporaryDirectory(prefix='neural-coco-') as tmp:
                yaml, report = prepare_dataset(source, Path(tmp)/'dataset', group_variants=args.group_variants)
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
