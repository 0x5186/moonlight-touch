#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@class VNCoreMLModel, VNCoreMLRequest;

NS_ASSUME_NONNULL_BEGIN
// Implemented by Neural Studio; both the offline and live detectors use the
// same private compiled model and preprocessing, without copying weights.
FOUNDATION_EXPORT NSURL * _Nullable NeuralCurrentModelURL(void);
FOUNDATION_EXPORT NSString *NeuralCurrentModelName(void);
FOUNDATION_EXPORT VNCoreMLModel * _Nullable NeuralLoadCoreML(NSURL *compiled, NSError **error);
FOUNDATION_EXPORT VNCoreMLModel * _Nullable NeuralLoadCoreMLWithInputSize(NSURL *compiled, CGSize * _Nullable inputSize, NSError **error);
FOUNDATION_EXPORT VNCoreMLRequest *NeuralObjectRequest(VNCoreMLModel *model);
NS_ASSUME_NONNULL_END
