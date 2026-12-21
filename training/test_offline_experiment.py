import unittest
import numpy as np
from PIL import Image
from offline_experiment import bbox_to_rect, background_rect, intersects, feature, original_key, chronological_holdout

class ExperimentTests(unittest.TestCase):
    def test_feature_dimension(self):
        x=feature(Image.new('L',(12,20)))
        self.assertEqual(x.shape,(756,))
        self.assertTrue(np.isfinite(x).all())
    def test_negative_does_not_intersect(self):
        occupied=[(20,20,40,40)]
        rect=background_rect(60,60,(10,10),occupied,np.random.default_rng(42))
        self.assertIsNotNone(rect)
        self.assertFalse(any(intersects(rect,x) for x in occupied))
        self.assertIsNone(background_rect(60,60,(60,60),occupied,np.random.default_rng(42)))
    def test_rect_validation(self):
        self.assertEqual(bbox_to_rect([0.3,1.3,4,5],20,20),(0,1,5,7))
        with self.assertRaises(ValueError):
            bbox_to_rect([-2,1,3,4],20,20)
    def test_original_and_chronological_split(self):
        self.assertEqual(original_key('clip_mp4-004_jpg.rf.hash.jpg'),'clip_mp4-004_jpg')
        keys=np.array([f'clip_mp4-{i:03d}_jpg' for i in range(30) for _ in range(2)])
        x=np.zeros((len(keys),2)); y=np.tile([0,1],30)
        data={s:{'keys':keys[i*20:(i+1)*20],'x':x[i*20:(i+1)*20],'y':y[i*20:(i+1)*20]} for i,s in enumerate(('train','valid','test'))}
        grouped=chronological_holdout(data)
        self.assertIsNotNone(grouped)
        tr,va,te=(set(grouped[s]['keys']) for s in ('train','valid','test'))
        self.assertFalse(tr&va or tr&te or va&te)
        self.assertLess(max(tr),min(te))

if __name__=='__main__': unittest.main()
