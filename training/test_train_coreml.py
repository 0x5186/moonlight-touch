import io
import json
from pathlib import Path
import tempfile
import sys
import unittest
from unittest.mock import patch
from types import SimpleNamespace as NS
import zipfile

from PIL import Image
from train_coreml import coco_box_to_yolo, prepare_dataset, export_detector, regroup_converted_images, verify_coreml_labels, backup_resume_checkpoint, coreml_compression_ops, main


def make_zip(path, *, category='humanoid', bad_box=False, rounding_box=False, duplicate=False, aug_overlap=False, shared_variants=False, traversal=False):
    with zipfile.ZipFile(path, 'w') as archive:
        for index, split in enumerate(('train', 'valid', 'test')):
            # Include a real positive and a distinct empty-label image per split.
            files = [f'{split}_positive.jpg', f'{split}_background.jpg']
            if shared_variants:
                files.append(f'shared_jpg.rf.{split}.jpg')
            if aug_overlap:
                files[0] = f'original_jpg.rf.{split}.jpg'
            images = []
            for i, filename in enumerate(files):
                shade = (30 if duplicate and i == 0 else 20+index*50+i*15)
                buf = io.BytesIO()
                Image.new('RGB',(100,80),(shade,shade,shade)).save(buf, format='JPEG')
                archive.writestr(f'{split}/{filename}', buf.getvalue())
                images.append({'id': i+1, 'file_name': filename, 'width': 100, 'height': 80})
            annotations = [{'id':1, 'image_id':1, 'category_id':1, 'bbox':([90,20,30,40] if bad_box else [70.01,20,30,40] if rounding_box else [10,20,30,40]), 'iscrowd':0}]
            if shared_variants:
                annotations.append({'id':2, 'image_id':3, 'category_id':1, 'bbox':[10,20,30,40], 'iscrowd':0})
            archive.writestr(f'{split}/_annotations.coco.json', json.dumps({'images':images, 'annotations':annotations, 'categories':[{'id':0,'name':category},{'id':1,'name':category}]}))
        if traversal:
            archive.writestr('../escape.txt','must not extract')


class PrepareTests(unittest.TestCase):
    def test_normalization(self):
        self.assertEqual(coco_box_to_yolo([10,20,30,40],100,80),(0.25,0.5,0.3,0.5))
    def test_accept_and_clip_small_rounding_overflow(self):
        for box, clipped in [
            ([70.01,20,30,60], (70.01,20,100,80)),
            ([-0.01,-0.01,30,40], (0,0,29.99,39.99)),
            ([70.02,20,30,60.02], (70.02,20,100,80)),
        ]:
            with self.subTest(box=box):
                x,y,w,h = coco_box_to_yolo(box,100,80)
                expected_left,expected_top,expected_right,expected_bottom = clipped
                self.assertAlmostEqual((x-w/2)*100,expected_left)
                self.assertAlmostEqual((x+w/2)*100,expected_right)
                self.assertAlmostEqual((y-h/2)*80,expected_top)
                self.assertAlmostEqual((y+h/2)*80,expected_bottom)
    def test_reject_outside_tolerance_or_empty_box(self):
        for box in ([70.03,20,30,40],[-0.03,20,30,40],[70,20,30,60.03],[-0.01,20,0.005,40],[10,20,0,40]):
            with self.subTest(box=box):
                with self.assertRaises(ValueError):
                    coco_box_to_yolo(box,100,80)
    def test_report_clipped_boxes(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); z=root/'images.zip'; make_zip(z,rounding_box=True)
            _, report=prepare_dataset(z,root/'converted')
            self.assertEqual(report['splits']['train']['rounding_clipped_boxes'],1)
            self.assertTrue(any('corrigé(s)' in warning for warning in report['warnings']))
    def test_happy_path_and_negatives(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); z=root/'images.zip'; make_zip(z)
            yaml, report=prepare_dataset(z,root/'converted')
            self.assertEqual(json.loads(yaml.read_text())['names'],['humanoid'])
            self.assertEqual(report['splits']['train'],{'images':2,'boxes':1,'negative_images':1})
            self.assertEqual((root/'converted/labels/train/000000.txt').read_text(),'0 0.250000000 0.500000000 0.300000000 0.500000000\n')
            self.assertEqual((root/'converted/labels/train/000001.txt').read_text(),'')
            self.assertTrue((root/'converted/images/val/000000.jpg').is_file())
    def test_reject_other_class(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); z=root/'images.zip'; make_zip(z,category='enemies')
            with self.assertRaisesRegex(ValueError,'Classe.*absente'):
                prepare_dataset(z,root/'converted')
    def test_reject_bad_box(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); z=root/'images.zip'; make_zip(z,bad_box=True)
            with self.assertRaisesRegex(ValueError,'hors image'):
                prepare_dataset(z,root/'converted')
    def test_reject_train_test_image_duplication(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); z=root/'images.zip'; make_zip(z,duplicate=True)
            with self.assertRaisesRegex(ValueError,'identique'):
                prepare_dataset(z,root/'converted')
    def test_reject_augmentation_leakage(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); z=root/'images.zip'; make_zip(z,aug_overlap=True)
            with self.assertRaisesRegex(ValueError,'Variantes'):
                prepare_dataset(z,root/'converted')
    def test_regroup_preserves_all_variants_and_test_holdout(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); z=root/'images.zip'; make_zip(z,shared_variants=True)
            _, report=prepare_dataset(z,root/'converted',group_variants=True)
            self.assertEqual(report['regrouping']['images_moved'],2)
            self.assertEqual(report['regrouping']['conflicting_groups'],1)
            self.assertEqual(report['regrouping']['moves'],{'train->test':1,'val->test':1})
            self.assertEqual([report['splits'][split]['images'] for split in ('train','val','test')],[2,2,5])
            for split in ('train','val','test'):
                images=list((root/'converted/images'/split).glob('*.jpg'))
                labels=list((root/'converted/labels'/split).glob('*.txt'))
                self.assertEqual({p.stem for p in images},{p.stem for p in labels})
            self.assertTrue((root/'converted/images/test/group-train-000002.jpg').exists())
            self.assertTrue((root/'converted/labels/test/group-train-000002.txt').exists())
            with zipfile.ZipFile(z) as original:
                self.assertIn('train/shared_jpg.rf.train.jpg',original.namelist())
    def test_regroup_rejects_empty_positive_split(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); z=root/'images.zip'; make_zip(z,aug_overlap=True)
            with self.assertRaisesRegex(ValueError,'aucune image annotée positive'):
                prepare_dataset(z,root/'converted',group_variants=True)
    def test_regroup_transitive_source_and_hash(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root)
            items=[]
            for split, source, digest in [('train','a','h1'),('val','a','h2'),('test','b','h2')]:
                image_dir=root/'images'/split
                label_dir=root/'labels'/split
                image_dir.mkdir(parents=True)
                label_dir.mkdir(parents=True)
                image=image_dir/'000001.jpg'; label=label_dir/'000001.txt'
                image.write_text(split); label.write_text(split)
                items.append(dict(split=split,source=source,digest=digest,image_path=image,label_path=label))
            result=regroup_converted_images(items,root)
            self.assertEqual(result['conflicting_groups'],1)
            self.assertEqual(result['images_moved'],2)
            self.assertEqual([item['split'] for item in items],['test']*3)
            self.assertEqual({p.read_text() for p in (root/'labels/test').glob('*.txt')},{'train','val','test'})
    def test_reject_traversal(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); z=root/'images.zip'; make_zip(z,traversal=True)
            with self.assertRaisesRegex(ValueError,'non autorisé'):
                prepare_dataset(z,root/'converted')
            self.assertFalse((root/'escape.txt').exists())

class ModelSelectionTests(unittest.TestCase):
    def test_select_model_or_default(self):
        for extra, expected in (([], 'yolo11n.pt'), (['--model','yolo11m.pt'], 'yolo11m.pt')):
            with self.subTest(expected=expected), tempfile.TemporaryDirectory() as root:
                argv=['train_coreml.py','own-images.zip','--output',root,*extra]
                with patch.object(sys,'argv',argv), patch('train_coreml.prepare_dataset', return_value=(Path('data.yaml'),{})), patch('train_coreml.train_detector') as train:
                    self.assertEqual(main(),0)
                    self.assertEqual(train.call_args.args[2].model,expected)
    def test_select_device_or_default(self):
        for extra, expected in (([], 'cpu'), (['--device','0'], '0')):
            with self.subTest(expected=expected), tempfile.TemporaryDirectory() as root:
                argv=['train_coreml.py','own-images.zip','--output',root,*extra]
                with patch.object(sys,'argv',argv), patch('train_coreml.prepare_dataset', return_value=(Path('data.yaml'),{})), patch('train_coreml.train_detector') as train:
                    self.assertEqual(main(),0)
                    self.assertEqual(train.call_args.args[2].device,expected)

    def test_reject_invalid_device_or_gpu_without_training(self):
        for argv in (['train_coreml.py','own-images.zip','--device','nonsense'],
                     ['train_coreml.py','own-images.zip','--prepare-only','--device','0'],
                     ['train_coreml.py','--export-only','best.pt','--device','0']):
            with self.subTest(argv=argv), patch.object(sys,'argv',argv), self.assertRaises(SystemExit) as error:
                main()
            self.assertEqual(error.exception.code,2)

    def test_resume_requires_dataset_and_excludes_model(self):
        for argv in (['train_coreml.py','--resume-from','last.pt'],
                     ['train_coreml.py','own-images.zip','--resume-from','last.pt','--model','yolo11m.pt']):
            with self.subTest(argv=argv), patch.object(sys,'argv',argv), self.assertRaises(SystemExit) as error:
                main()
            self.assertEqual(error.exception.code,2)

    def test_resume_backup_and_dataset_mismatch(self):
        with tempfile.TemporaryDirectory() as root:
            trial=Path(root)/'old'
            weights=trial/'runs'/'train'/'weights'
            weights.mkdir(parents=True)
            data_report={'class':'humanoid','splits':{'train':{'images':5}}}
            (trial/'dataset-report.json').write_text(json.dumps(data_report))
            (weights/'last.pt').write_bytes(b'last')
            (weights/'best.pt').write_bytes(b'best')
            output=Path(root)/'new'
            output.mkdir()
            backup=backup_resume_checkpoint(weights/'last.pt',output,data_report)
            self.assertEqual(backup.read_bytes(),b'last')
            self.assertEqual((backup.parent/'best.pt').read_bytes(),b'best')
            (weights/'last.pt').write_bytes(b'changed')
            self.assertEqual(backup.read_bytes(),b'last')
            with self.assertRaises(ValueError):
                backup_resume_checkpoint(weights/'last.pt',output,{'class':'other'})

    def test_reject_arbitrary_model_path(self):
        with patch.object(sys,'argv',['train_coreml.py','own-images.zip','--model','unknown.pt']):
            with self.assertRaises(SystemExit) as error:
                main()
            self.assertEqual(error.exception.code,2)


class CoreMLLabelTests(unittest.TestCase):
    @staticmethod
    def layout(labels, width, numeric=(), output_width=None):
        def feature(name, width, dynamic=False):
            array = NS(shape=[] if dynamic else [100, width],
                       shapeRange=NS(sizeRanges=[NS(lowerBound=0, upperBound=-1),
                                                  NS(lowerBound=width, upperBound=width)]))
            return NS(name=name, type=NS(WhichOneof=lambda _: 'multiArrayType', multiArrayType=array))
        stage = NS(stringClassLabels=NS(vector=labels), int64ClassLabels=NS(vector=list(numeric)),
                   confidenceInputFeatureName='scores', confidenceOutputFeatureName='confidence')
        return NS(nonMaximumSuppression=stage,
                  description=NS(input=[feature('scores', width)],
                                 output=[feature('confidence', output_width or width, dynamic=True)]))
    def test_single_class(self):
        self.assertEqual(verify_coreml_labels(self.layout(['humanoid'],1)),0)
    def test_documented_padding(self):
        labels=['humanoid']+[str(i) for i in range(1,80)]
        self.assertEqual(verify_coreml_labels(self.layout(labels,80)),79)
    def test_reject_other_classes_and_malformed_padding(self):
        labels=['humanoid']+[str(i) for i in range(1,80)]
        for wrong in (['other'], ['humanoid','person'], labels[:-1], labels[:3]+['cat']+labels[4:]):
            with self.subTest(labels=wrong):
                with self.assertRaises(ValueError):
                    verify_coreml_labels(self.layout(wrong,80))
    def test_reject_inconsistent_dimensions(self):
        labels=['humanoid']+[str(i) for i in range(1,80)]
        for layout in (self.layout(labels,1), self.layout(labels,80,output_width=1),
                       self.layout(labels,80,numeric=[0])):
            with self.assertRaises(ValueError):
                verify_coreml_labels(layout)


class ExportOrchestrationTests(unittest.TestCase):
    def test_export_packages_verified_model_only(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); checkpoint=root/'best.pt'; checkpoint.write_bytes(b'fake checkpoint')
            exported=root/'best.mlpackage'; exported.mkdir(); (exported/'Manifest.json').write_text('{}')
            output=root/'output'; output.mkdir()
            class FakeYOLO:
                def __init__(self, path):
                    self.names={0:'humanoid'}
                def export(self, **kwargs):
                    self.assert_args=kwargs
                    if kwargs.get('nms') is not True: raise AssertionError('NMS must be embedded')
                    return str(exported)
            with patch('train_coreml.local_ultralytics', return_value=FakeYOLO), patch('train_coreml.verify_coreml', return_value={'nms':True}) as check:
                export_detector(checkpoint, output,416)
                check.assert_called_once_with(exported)
            self.assertTrue((output/'Humanoid.mlpackage/Manifest.json').is_file())
            with zipfile.ZipFile(output/'Humanoid-model.zip') as archive:
                self.assertIn('Humanoid.mlpackage/Manifest.json',archive.namelist())
                self.assertFalse(any('best.pt' in n for n in archive.namelist()))
    def test_int8_export_isolated_and_verified(self):
        for compressed in (True, False):
            with self.subTest(compressed=compressed), tempfile.TemporaryDirectory() as root:
                root=Path(root); checkpoint=root/'best.pt'; checkpoint.write_bytes(b'original')
                original=root/'best.mlpackage'; original.mkdir(); (original/'Manifest.json').write_text('original')
                output=root/'output'; output.mkdir()
                seen=[]
                class FakeYOLO:
                    def __init__(self, path):
                        self.path=Path(path); self.names={0:'humanoid'}
                        seen.append(self.path)
                        assert self.path != checkpoint and self.path.read_bytes()==b'original'
                    def export(self, **kwargs):
                        assert kwargs == dict(format='coreml',nms=True,imgsz=416,batch=1,device='cpu',int8=True)
                        exported=self.path.with_suffix('.mlpackage')
                        exported.mkdir(); (exported/'Manifest.json').write_text('compressed')
                        return str(exported)
                validation={'nms':True,'image_size':[416,416],'compression_ops':{'constexpr_lut_to_dense':1} if compressed else {}}
                with patch('train_coreml.local_ultralytics',return_value=FakeYOLO), patch('train_coreml.verify_coreml',return_value=validation):
                    if compressed:
                        export_detector(checkpoint,output,416,int8=True)
                        self.assertTrue((output/'Humanoid-INT8.mlpackage/Manifest.json').is_file())
                        with zipfile.ZipFile(output/'Humanoid-INT8-model.zip') as archive:
                            self.assertIn('Humanoid-INT8.mlpackage/Manifest.json',archive.namelist())
                            self.assertFalse(any(n.endswith('.pt') for n in archive.namelist()))
                    else:
                        with self.assertRaisesRegex(ValueError,'Aucune compression'):
                            export_detector(checkpoint,output,416,int8=True)
                        self.assertFalse((output/'Humanoid-INT8.mlpackage').exists())
                self.assertEqual(checkpoint.read_bytes(),b'original')
                self.assertEqual((original/'Manifest.json').read_text(),'original')
                self.assertFalse(seen[0].exists())

    def test_compression_operator_traversal(self):
        from types import SimpleNamespace as NS
        def block(*ops):
            return NS(operations=[NS(type=kind,blocks=children) for kind,children in ops])
        ml=NS(WhichOneof=lambda _: 'mlProgram',mlProgram=NS(functions={'main':NS(block_specializations={
            'CoreML5':block(('constexpr_lut_to_dense',[]),('cond',[block(('constexpr_affine_dequantize',[]))]),('const',[]))
        })}))
        pipeline=NS(WhichOneof=lambda _: 'pipeline',pipeline=NS(models=[ml]))
        self.assertEqual(coreml_compression_ops(pipeline),{'constexpr_lut_to_dense':1,'constexpr_affine_dequantize':1})

    def test_int8_requires_export_only(self):
        with patch.object(sys,'argv',['train_coreml.py','own-images.zip','--export-int8']), self.assertRaises(SystemExit) as error:
            main()
        self.assertEqual(error.exception.code,2)

    def test_export_rejects_nonhumanoid_checkpoint(self):
        with tempfile.TemporaryDirectory() as root:
            root=Path(root); checkpoint=root/'best.pt'; checkpoint.write_bytes(b'fake checkpoint')
            class FakeYOLO:
                def __init__(self, path): self.names={0:'other'}
            with patch('train_coreml.local_ultralytics', return_value=FakeYOLO):
                with self.assertRaisesRegex(ValueError,'classe humanoid'):
                    export_detector(checkpoint,root,416)
            self.assertFalse((root/'Humanoid.mlpackage').exists())

if __name__ == '__main__': unittest.main()
