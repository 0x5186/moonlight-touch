#!/usr/bin/env python3
"""Offline recognition experiment on annotated image crops, not an object detector.

Reads a COCO ZIP without extracting or modifying it. No model is exported, no
video stream or game inputs are used. Metrics measure crop classification only.
"""
from __future__ import annotations

import argparse
import collections
import io
import json
import math
import re
import warnings
import zipfile
from pathlib import PurePosixPath

import numpy as np
from PIL import Image
from sklearn.exceptions import ConvergenceWarning
from sklearn.metrics import balanced_accuracy_score, confusion_matrix, precision_score, recall_score
from sklearn.neural_network import MLPClassifier
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler
from threadpoolctl import threadpool_limits

SPLITS = ('train', 'valid', 'test')
MAX_ENTRY = 30_000_000


def read_member(archive, path):
    info = archive.getinfo(path)
    if info.file_size > MAX_ENTRY:
        raise ValueError(f'Archive member too large: {path}')
    return archive.read(info)


def bbox_to_rect(box, width, height):
    if len(box) != 4 or not all(math.isfinite(v) for v in box):
        raise ValueError(f'Invalid COCO box: {box}')
    x, y, w, h = box
    if w <= 0 or h <= 0 or x < -0.01 or y < -0.01 or x+w > width+0.01 or y+h > height+0.01:
        raise ValueError(f'Box outside image: {box}, {width}x{height}')
    r = (max(0, math.floor(x)), max(0, math.floor(y)), min(width, math.ceil(x+w)), min(height, math.ceil(y+h)))
    if r[2] <= r[0] or r[3] <= r[1]:
        raise ValueError('Empty crop')
    return r


def intersects(a, b):
    return min(a[2], b[2]) > max(a[0], b[0]) and min(a[3], b[3]) > max(a[1], b[1])


def background_rect(width, height, size, occupied, rng):
    w, h = size
    if w > width or h > height:
        return None
    for _ in range(80):
        x = int(rng.integers(0, width-w+1))
        y = int(rng.integers(0, height-h+1))
        rect = (x, y, x+w, y+h)
        if not any(intersects(rect, box) for box in occupied):
            return rect
    return None


def feature(crop):
    # Normalized histograms of gradient directions from fixed-size grayscale crops.
    a = np.asarray(crop.convert('L').resize((32,64), Image.Resampling.BILINEAR), dtype=np.float32) / 255
    gy, gx = np.gradient(a)
    mag = np.hypot(gx, gy)
    bins = (np.arctan2(gy, gx) % np.pi * (9/np.pi)).astype(np.int32) % 9
    hist = np.zeros((8,4,9), dtype=np.float32)
    for y in range(8):
        for x in range(4):
            sl = (slice(y*8,(y+1)*8), slice(x*8,(x+1)*8))
            hist[y,x] = np.bincount(bins[sl].ravel(), weights=mag[sl].ravel(), minlength=9)
    blocks = []
    for y in range(7):
        for x in range(3):
            block = hist[y:y+2,x:x+2].ravel().copy()
            block /= np.sqrt(np.dot(block,block)+1e-6)
            blocks.append(block)
    return np.concatenate(blocks)


def original_key(filename):
    return PurePosixPath(filename).name.split('.rf.')[0]


def load_dataset(path, category, seed):
    result = {}
    with zipfile.ZipFile(path) as archive:
        for idx, split in enumerate(SPLITS):
            rng = np.random.default_rng(seed+idx)
            member = f'{split}/_annotations.coco.json'
            data = json.loads(read_member(archive, member))
            cats = {c['id'] for c in data['categories'] if c['name'].casefold() == category.casefold()}
            if not cats:
                raise ValueError(f'Category {category!r} absent from {split}')
            images = {im['id']: im for im in data['images']}
            by_image = collections.defaultdict(list)
            for ann in data['annotations']:
                if ann['image_id'] not in images:
                    raise ValueError('Annotation references unknown image')
                by_image[ann['image_id']].append(ann)
            xs, ys, keys = [], [], []
            source_names = set()
            empty = 0
            unmatched = 0
            for image_id, metadata in images.items():
                name = metadata['file_name']
                if PurePosixPath(name).name != name or '\\' in name:
                    raise ValueError('Expected simple image filenames in COCO ZIP')
                key = original_key(name)
                source_names.add(key)
                with Image.open(io.BytesIO(read_member(archive, f'{split}/{name}'))) as image:
                    image.load()
                    width, height = image.size
                    if (width,height) != (metadata['width'],metadata['height']):
                        raise ValueError(f'Size mismatch: {name}')
                    annotations = by_image[image_id]
                    occupied = [bbox_to_rect(a['bbox'],width,height) for a in annotations]
                    positive = [rect for a,rect in zip(annotations,occupied) if a['category_id'] in cats]
                    if not positive:
                        empty += 1
                        # Use modest random crops from fully unannotated scenes as negatives.
                        if not occupied:
                            for _ in range(2):
                                w, h = max(1,width//10), max(1,height//6)
                                rect = background_rect(width,height,(w,h),occupied,rng)
                                if rect:
                                    xs.append(feature(image.crop(rect))); ys.append(0); keys.append(key)
                    for rect in positive:
                        xs.append(feature(image.crop(rect))); ys.append(1); keys.append(key)
                        size = (rect[2]-rect[0],rect[3]-rect[1])
                        negative = background_rect(width,height,size,occupied,rng)
                        if negative is None:
                            unmatched += 1
                        else:
                            xs.append(feature(image.crop(negative))); ys.append(0); keys.append(key)
            if set(ys) != {0, 1}:
                raise ValueError(f'{split} must contain both annotated and background crops')
            result[split] = {'x': np.asarray(xs),'y': np.asarray(ys),'keys':np.asarray(keys),'stats':{
                'images':len(images),'source_names':len(source_names),'images_without_selected_annotation':empty,
                'annotated_crops':int(sum(ys)),'background_crops':int(len(ys)-sum(ys)),
                'unmatched_negative_crops':unmatched}}
    return result


def evaluate(model, x, y):
    pred = model.predict(x)
    tn,fp,fn,tp = confusion_matrix(y,pred,labels=[0,1]).ravel()
    return {'crops': len(y), 'balanced_accuracy':round(float(balanced_accuracy_score(y,pred)),4),
            'precision':round(float(precision_score(y,pred,zero_division=0)),4),
            'recall':round(float(recall_score(y,pred,zero_division=0)),4),
            'confusion':{'true_background':int(tn),'background_called_annotated':int(fp),
                         'annotated_called_background':int(fn),'true_annotated':int(tp)}}


def experiment(data, seed, epochs):
    model = make_pipeline(StandardScaler(),MLPClassifier(hidden_layer_sizes=(48,16),max_iter=epochs,
        alpha=0.01,random_state=seed,solver='adam',batch_size=64))
    with threadpool_limits(limits=2), warnings.catch_warnings(record=True) as captured:
        warnings.simplefilter('always',ConvergenceWarning)
        model.fit(data['train']['x'],data['train']['y'])
        return {'model':'MLP 48-16 on gradient histograms','epochs':int(model[-1].n_iter_),
                'converged_without_iteration_limit_warning':not any(issubclass(w.category,ConvergenceWarning) for w in captured),
                'results':{s:evaluate(model,data[s]['x'],data[s]['y']) for s in SPLITS}}


def chronological_holdout(data):
    # Optional second experiment: hold out a later contiguous set of frames.
    # Group augmentation variants by original filename and avoid a random
    # frame split when all images are from a single recording.
    keys = sorted(set(k for d in data.values() for k in d['keys']))
    parsed = [re.fullmatch(r'(.*)_mp4-(\d+)_jpg',str(k)) for k in keys]
    if not keys or not all(parsed) or len({p.group(1) for p in parsed}) != 1:
        return None
    ordered = [k for k,p in sorted(zip(keys,parsed),key=lambda pair:int(pair[1].group(2)))]
    n = len(ordered)
    if n < 20:
        return None
    a, b = int(n*0.65), int(n*0.80)
    assignments = {'train':set(ordered[:a]),'valid':set(ordered[a:b]),'test':set(ordered[b:])}
    xs = np.concatenate([data[s]['x'] for s in SPLITS]); ys = np.concatenate([data[s]['y'] for s in SPLITS]); all_keys=np.concatenate([data[s]['keys'] for s in SPLITS]); out={}
    for split, allowed in assignments.items():
        mask = np.isin(all_keys,list(allowed))
        out[split]={'x':xs[mask],'y':ys[mask],'keys':all_keys[mask]}
        if set(out[split]['y']) != {0,1}:
            return None
    return out


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('dataset',help='COCO ZIP with train/valid/test splits')
    parser.add_argument('--category',default='humanoid',help='Existing annotation label (case insensitive)')
    parser.add_argument('--epochs',type=int,default=40)
    parser.add_argument('--seed',type=int,default=42)
    args=parser.parse_args()
    if args.epochs < 1:
        parser.error('--epochs must be positive')
    data=load_dataset(args.dataset,args.category,args.seed)
    source_sets={s:set(data[s]['keys']) for s in SPLITS}
    overlap={f'{a}/{b}':len(source_sets[a]&source_sets[b]) for a,b in [('train','valid'),('train','test'),('valid','test')]}
    result={'category':args.category,'dataset':{s:data[s]['stats'] for s in SPLITS},'source_name_overlap':overlap,
            'scope':'Offline annotated-crop vs sampled-background classification, not whole-image detection.'}
    result['supplied_split']=experiment(data,args.seed,args.epochs)
    temporal=chronological_holdout(data)
    if temporal is not None:
        result['chronological_same_recording_holdout']={'source_names':{s:len(set(temporal[s]['keys'])) for s in SPLITS},**experiment(temporal,args.seed,args.epochs)}
    print(json.dumps(result,indent=2))

if __name__=='__main__':
    main()
