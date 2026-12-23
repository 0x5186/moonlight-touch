#import "NeuralStudioViewController.h"
#import "NeuralModelAccess.h"
#import <Vision/Vision.h>
#import <CoreML/CoreML.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <math.h>
#import <string.h>
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSUInteger, StudioPickerPurpose) { StudioPickImage, StudioPickDataset, StudioExportDataset, StudioPickModel };
static NSString *const StudioDatasetFileKey = @"NeuralStudioDatasetFile";
static NSString *const StudioDatasetNameKey = @"NeuralStudioDatasetName";
static const unsigned long long StudioDatasetLimit = 250ULL * 1024 * 1024;
static const unsigned long long StudioImageLimit = 32ULL * 1024 * 1024;
static const unsigned long long StudioModelLimit = 150ULL * 1024 * 1024;
static NSString *const StudioModelFileKey=@"NeuralStudioModelFile";
static NSString *const StudioModelNameKey=@"NeuralStudioModelName";

static NSURL *StudioDatasetDirectory(NSError **error) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *support=[fm URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:error];
    if (!support) return nil;
    NSURL *directory=[support URLByAppendingPathComponent:@"NeuralDatasets" isDirectory:YES];
    if (![fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    // The dataset is a user-imported, reproducible local copy.
    [directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL];
    return directory;
}

static NSURL *StudioCurrentDataset(void) {
    NSString *file=[NSUserDefaults.standardUserDefaults stringForKey:StudioDatasetFileKey];
    if (!file.length || ![file.pathExtension.lowercaseString isEqualToString:@"zip"] ||
        ![file.lastPathComponent isEqualToString:file]) return nil;
    NSURL *directory=StudioDatasetDirectory(NULL);
    NSURL *url=[directory URLByAppendingPathComponent:file isDirectory:NO];
    if (!url || ![NSFileManager.defaultManager fileExistsAtPath:url.path]) return nil;
    return url;
}

static NSError *StudioError(NSString *message) {
    return [NSError errorWithDomain:@"MoonlightNeuralStudio" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}

static BOOL StudioCheckSize(NSURL *url, unsigned long long limit, NSError **error) {
    NSNumber *size=nil, *regular=nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:error] ||
        ![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:error]) return NO;
    if (!regular.boolValue || size.unsignedLongLongValue == 0 || size.unsignedLongLongValue > limit) {
        if (error) *error=StudioError([NSString stringWithFormat:@"Fichier vide, invalide ou trop volumineux (maximum %llu Mio).",limit/(1024*1024)]);
        return NO;
    }
    return YES;
}

static NSURL *StudioModelDirectory(NSError **error) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *support=[fm URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:error];
    if (!support) return nil;
    NSURL *directory=[support URLByAppendingPathComponent:@"NeuralModels" isDirectory:YES];
    if (![fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    [directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL];
    return directory;
}

NSURL *NeuralCurrentModelURL(void) {
    NSString *file=[NSUserDefaults.standardUserDefaults stringForKey:StudioModelFileKey];
    if (!file.length || ![file.pathExtension.lowercaseString isEqualToString:@"mlmodelc"] ||
        ![file.lastPathComponent isEqualToString:file]) return nil;
    NSURL *url=[StudioModelDirectory(NULL) URLByAppendingPathComponent:file isDirectory:YES];
    BOOL directory=NO;
    if (!url || ![NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&directory] || !directory) return nil;
    return url;
}

NSString *NeuralCurrentModelName(void) {
    return [NSUserDefaults.standardUserDefaults stringForKey:StudioModelNameKey] ?: @"Core ML";
}

static BOOL StudioCheckModelSource(NSURL *url, NSError **error) {
    NSString *ext=url.pathExtension.lowercaseString;
    NSNumber *isLink=nil;
    if (![url getResourceValue:&isLink forKey:NSURLIsSymbolicLinkKey error:error]) return NO;
    if (isLink.boolValue) { if (error) *error=StudioError(@"Les liens symboliques ne sont pas acceptés."); return NO; }
    if ([ext isEqualToString:@"mlmodel"]) return StudioCheckSize(url,StudioModelLimit,error);
    if (![ext isEqualToString:@"mlpackage"]) {
        if (error) *error=StudioError(@"Choisis un modèle .mlmodel ou .mlpackage, pas un ZIP de données.");
        return NO;
    }
    NSNumber *directory=nil;
    if (![url getResourceValue:&directory forKey:NSURLIsDirectoryKey error:error]) return NO;
    if (!directory.boolValue) { if (error) *error=StudioError(@"Paquet Core ML invalide."); return NO; }
    NSArray *keys=@[NSURLIsSymbolicLinkKey,NSURLIsDirectoryKey,NSURLIsRegularFileKey,NSURLFileSizeKey];
    __block NSError *enumerationError=nil;
    NSDirectoryEnumerator<NSURL *> *enumerator=[NSFileManager.defaultManager enumeratorAtURL:url includingPropertiesForKeys:keys options:0 errorHandler:^BOOL(NSURL *failedURL,NSError *failure) {
        enumerationError=failure;
        return NO;
    }];
    if (!enumerator) { if (error) *error=StudioError(@"Impossible de lire le paquet Core ML."); return NO; }
    unsigned long long total=0;
    NSUInteger entries=0;
    for (NSURL *member in enumerator) {
        NSDictionary *values=[member resourceValuesForKeys:keys error:error];
        if (!values) return NO;
        BOOL link=[values[NSURLIsSymbolicLinkKey] boolValue];
        BOOL dir=[values[NSURLIsDirectoryKey] boolValue];
        BOOL regular=[values[NSURLIsRegularFileKey] boolValue];
        if (link || (!dir && !regular) || ++entries>2000) {
            if (error) *error=StudioError(@"Paquet Core ML invalide ou trop complexe.");
            return NO;
        }
        if (regular) {
            unsigned long long size=[values[NSURLFileSizeKey] unsignedLongLongValue];
            if (size>StudioModelLimit-total) {
                if (error) *error=StudioError(@"Paquet Core ML trop volumineux (maximum 150 Mio).");
                return NO;
            }
            total+=size;
        }
    }
    if (enumerationError || !total) {
        if (error) *error=enumerationError ?: StudioError(@"Paquet Core ML vide.");
        return NO;
    }
    return YES;
}

VNCoreMLModel *NeuralLoadCoreMLWithInputSize(NSURL *compiled, CGSize *inputSize, NSError **error) {
    if (inputSize) *inputSize=CGSizeZero;
    MLModelConfiguration *configuration=[[MLModelConfiguration alloc] init];
    configuration.computeUnits=MLComputeUnitsAll;
    MLModel *model=[MLModel modelWithContentsOfURL:compiled configuration:configuration error:error];
    if (!model) return nil;
    if (inputSize) {
        for (MLFeatureDescription *feature in model.modelDescription.inputDescriptionsByName.allValues) {
            if (feature.type==MLFeatureTypeImage && feature.imageConstraint) {
                *inputSize=CGSizeMake(feature.imageConstraint.pixelsWide,feature.imageConstraint.pixelsHigh);
                break;
            }
        }
    }
    return [VNCoreMLModel modelForMLModel:model error:error];
}

VNCoreMLModel *NeuralLoadCoreML(NSURL *compiled, NSError **error) {
    return NeuralLoadCoreMLWithInputSize(compiled,NULL,error);
}

VNCoreMLRequest *NeuralObjectRequest(VNCoreMLModel *model) {
    VNCoreMLRequest *request=[[VNCoreMLRequest alloc] initWithModel:model completionHandler:nil];
    request.imageCropAndScaleOption=VNImageCropAndScaleOptionScaleFill;
    return request;
}

// A plain-image smoke test distinguishes Vision-compatible object detectors
// from classifiers and raw-tensor models. It is not a detection-accuracy test.
static BOOL StudioValidateDetector(VNCoreMLModel *model,NSError **error) {
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    if (!space) { if (error) *error=StudioError(@"Impossible de préparer l’image de test."); return NO; }
    CGContextRef context=CGBitmapContextCreate(NULL,32,32,8,32*4,space,kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) { if (error) *error=StudioError(@"Impossible de préparer l’image de test."); return NO; }
    CGContextSetRGBFillColor(context,0.5,0.5,0.5,1.0);
    CGContextFillRect(context,CGRectMake(0,0,32,32));
    CGImageRef image=CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (!image) { if (error) *error=StudioError(@"Impossible de préparer l’image de test."); return NO; }
    VNCoreMLRequest *request=NeuralObjectRequest(model);
    VNImageRequestHandler *handler=[[VNImageRequestHandler alloc] initWithCGImage:image options:@{}];
    BOOL ok=[handler performRequests:@[request] error:error];
    CGImageRelease(image);
    if (!ok) return NO;
    for (id result in request.results) {
        if (![result isKindOfClass:VNRecognizedObjectObservation.class]) {
            if (error) *error=StudioError(@"Sortie non compatible : il faut un détecteur Core ML avec résultats d’objets Vision, pas un classifieur ou des tenseurs bruts.");
            return NO;
        }
    }
    return YES;
}

static NSURL *StudioCompileModel(NSURL *source,VNCoreMLModel **loaded,NSError **error) {
    if (!StudioCheckModelSource(source,error)) return nil;
    // Called only on the private Studio worker queue.
    NSURL *compiled=[MLModel compileModelAtURL:source error:error];
    if (!compiled) return nil;
    NSURL *directory=StudioModelDirectory(error);
    if (!directory) { [NSFileManager.defaultManager removeItemAtURL:compiled error:NULL]; return nil; }
    NSURL *destination=[directory URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mlmodelc"] isDirectory:YES];
    if (![NSFileManager.defaultManager moveItemAtURL:compiled toURL:destination error:error]) {
        [NSFileManager.defaultManager removeItemAtURL:compiled error:NULL];
        [NSFileManager.defaultManager removeItemAtURL:destination error:NULL];
        return nil;
    }
    VNCoreMLModel *model=NeuralLoadCoreML(destination,error);
    if (!model || !StudioValidateDetector(model,error)) {
        [NSFileManager.defaultManager removeItemAtURL:destination error:NULL];
        return nil;
    }
    if (loaded) *loaded=model;
    return destination;
}

static BOOL StudioHumanClass(VNRecognizedObjectObservation *observation) {
    NSString *label=[observation.labels.firstObject.identifier.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [@[@"person",@"human",@"humanoid",@"people",@"mannequin"] containsObject:label ?: @""];
}

// A dataset archive is stored as-is and is never extracted or executed.
static NSURL *StudioCopyZIP(NSURL *source, NSError **error) {
    if (![source.pathExtension.lowercaseString isEqualToString:@"zip"]) {
        if (error) *error=StudioError(@"Sélectionne un fichier ZIP.");
        return nil;
    }
    if (!StudioCheckSize(source,StudioDatasetLimit,error)) return nil;
    NSFileHandle *handle=[NSFileHandle fileHandleForReadingFromURL:source error:error];
    if (!handle) return nil;
    NSData *prefix=[handle readDataUpToLength:4 error:error];
    [handle closeAndReturnError:NULL];
    const uint8_t expected[4]={0x50,0x4b,0x03,0x04};
    if (prefix.length != sizeof(expected) || memcmp(prefix.bytes,expected,sizeof(expected))!=0) {
        if (error && !*error) *error=StudioError(@"Le fichier ne commence pas par une signature ZIP valide.");
        return nil;
    }
    NSURL *directory=StudioDatasetDirectory(error);
    if (!directory) return nil;
    NSURL *destination=[directory URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"zip"] isDirectory:NO];
    if (![NSFileManager.defaultManager copyItemAtURL:source toURL:destination error:error]) {
        [NSFileManager.defaultManager removeItemAtURL:destination error:NULL];
        return nil;
    }
    return destination;
}

// Decode a bounded, orientation-normalized still image. No stream frame access.
static CGImageRef StudioReadImage(NSURL *url, NSError **error) CF_RETURNS_RETAINED {
    if (!StudioCheckSize(url,StudioImageLimit,error)) return NULL;
    NSDictionary *sourceOptions=@{(__bridge NSString *)kCGImageSourceShouldCache:@NO};
    CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)url,(__bridge CFDictionaryRef)sourceOptions);
    if (!source) {
        if (error) *error=StudioError(@"Impossible de lire cette image.");
        return NULL;
    }
    CFStringRef sourceType=CGImageSourceGetType(source);
    UTType *type=sourceType?[UTType typeWithIdentifier:(__bridge NSString *)sourceType]:nil;
    if (!type || ![type conformsToType:UTTypeImage]) {
        CFRelease(source);
        if (error) *error=StudioError(@"Ce fichier n’est pas une image prise en charge.");
        return NULL;
    }
    NSDictionary *options=@{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                            (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
                            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@1600,
                            (__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES};
    CGImageRef image=CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image && error) *error=StudioError(@"Décodage de l’image impossible.");
    return image;
}

static UIImage *StudioRenderResult(UIImage *image, NSArray<VNDetectedObjectObservation *> *observations) {
    if (!image || image.size.width<=0 || image.size.height<=0) return image;
    UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat defaultFormat];
    format.scale=1;
    format.opaque=YES;
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:image.size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake(0,0,image.size.width,image.size.height)];
        CGContextRef cg=context.CGContext;
        CGContextSetStrokeColorWithColor(cg,[UIColor colorWithRed:.25 green:1 blue:.55 alpha:1].CGColor);
        CGContextSetLineWidth(cg,MAX(2.0,MIN(image.size.width,image.size.height)*0.004));
        CGRect bounds=CGRectMake(0,0,image.size.width,image.size.height);
        for (VNDetectedObjectObservation *observation in observations) {
            CGRect n=observation.boundingBox;
            if (!isfinite(n.origin.x) || !isfinite(n.origin.y) || !isfinite(n.size.width) || !isfinite(n.size.height)) continue;
            // Vision uses a normalized, lower-left origin; UIKit uses top-left.
            CGRect rect=CGRectMake(n.origin.x*image.size.width,(1.0-CGRectGetMaxY(n))*image.size.height,
                                   n.size.width*image.size.width,n.size.height*image.size.height);
            rect=CGRectIntersection(bounds,rect);
            if (!CGRectIsNull(rect) && !CGRectIsEmpty(rect)) CGContextStrokeRect(cg,rect);
        }
    }];
}

@interface NeuralStudioViewController () <UIDocumentPickerDelegate>
@end

@implementation NeuralStudioViewController {
    dispatch_queue_t _workQueue;
    StudioPickerPurpose _pickerPurpose;
    UILabel *_resultLabel;
    UIImageView *_preview;
    UILabel *_datasetLabel, *_modelLabel;
    UIButton *_imageButton, *_importButton, *_exportButton, *_deleteButton, *_importModelButton, *_getModelButton, *_deleteModelButton;
    VNCoreMLModel *_customModel;
    UIActivityIndicatorView *_spinner;
    BOOL _busy;
}

- (UILabel *)label:(NSString *)text style:(UIFontTextStyle)style {
    UILabel *label=[[UILabel alloc] init];
    label.text=text;
    label.font=[UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory=YES;
    label.numberOfLines=0;
    label.textColor=[style isEqualToString:UIFontTextStyleFootnote]?UIColor.secondaryLabelColor:UIColor.labelColor;
    return label;
}

- (UIButton *)button:(NSString *)title action:(SEL)action primary:(BOOL)primary {
    UIButtonConfiguration *configuration=primary?[UIButtonConfiguration filledButtonConfiguration]:[UIButtonConfiguration tintedButtonConfiguration];
    configuration.title=title;
    configuration.cornerStyle=UIButtonConfigurationCornerStyleMedium;
    UIButton *button=[UIButton buttonWithConfiguration:configuration primaryAction:nil];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active=YES;
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"Neural Studio";
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Fermer" style:UIBarButtonItemStyleDone target:self action:@selector(closeStudio)];
    self.view.backgroundColor=UIColor.systemBackgroundColor;
    _workQueue=dispatch_queue_create("com.moonlight.neural.studio.offline",DISPATCH_QUEUE_SERIAL);

    UIScrollView *scroll=[[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:scroll];
    UIStackView *stack=[[UIStackView alloc] init];
    stack.axis=UILayoutConstraintAxisVertical;
    stack.spacing=12;
    stack.translatesAutoresizingMaskIntoConstraints=NO;
    [scroll addSubview:stack];
    UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40]
    ]];

    [stack addArrangedSubview:[self label:@"Reconnaissance visuelle" style:UIFontTextStyleTitle2]];
    [stack addArrangedSubview:[self label:@"Analyse d’une image choisie dans Fichiers, hors session. Détecteur généraliste par défaut ou modèle Core ML importé." style:UIFontTextStyleFootnote]];
    _modelLabel=[self label:@"" style:UIFontTextStyleSubheadline];
    [stack addArrangedSubview:_modelLabel];
    _getModelButton=[self button:@"Télécharger YOLOv3 Tiny FP16 (17,7 Mo)" action:@selector(openModelDownload) primary:NO];
    [stack addArrangedSubview:_getModelButton];
    _importModelButton=[self button:@"Importer / remplacer le modèle Core ML" action:@selector(pickModel) primary:YES];
    [stack addArrangedSubview:_importModelButton];
    _deleteModelButton=[self button:@"Revenir à Apple Vision" action:@selector(confirmDeleteModel) primary:NO];
    [stack addArrangedSubview:_deleteModelButton];
    [stack addArrangedSubview:[self label:@"Fichier .mlmodel ou .mlpackage compatible Vision (150 Mio maximum). Pour les modèles personnalisés, utiliser une classe person, human ou humanoid. Aucun apprentissage à partir du ZIP sur l’iPhone." style:UIFontTextStyleFootnote]];
    _imageButton=[self button:@"Choisir une image" action:@selector(pickImage) primary:YES];
    [stack addArrangedSubview:_imageButton];
    _spinner=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.hidesWhenStopped=YES;
    [stack addArrangedSubview:_spinner];
    _preview=[[UIImageView alloc] init];
    _preview.contentMode=UIViewContentModeScaleAspectFit;
    _preview.backgroundColor=UIColor.secondarySystemBackgroundColor;
    _preview.layer.cornerRadius=10;
    _preview.clipsToBounds=YES;
    _preview.accessibilityLabel=@"Image importée et résultat de la reconnaissance";
    _preview.isAccessibilityElement=YES;
    NSLayoutConstraint *previewHeight=[_preview.heightAnchor constraintEqualToConstant:240];
    previewHeight.priority=UILayoutPriorityRequired-1;
    previewHeight.active=YES;
    [stack addArrangedSubview:_preview];
    _preview.hidden=YES;
    _resultLabel=[self label:@"Aucune image analysée." style:UIFontTextStyleSubheadline];
    [stack addArrangedSubview:_resultLabel];
    [stack setCustomSpacing:28 afterView:_resultLabel];

    [stack addArrangedSubview:[self label:@"Dataset d’entraînement" style:UIFontTextStyleTitle2]];
    [stack addArrangedSubview:[self label:@"Conserve un ZIP d’images et d’annotations COCO dans Moonlight. Le ZIP est une source d’entraînement, pas un modèle : il n’est pas extrait ni utilisé pour entraîner l’IA sur l’iPhone." style:UIFontTextStyleFootnote]];
    _datasetLabel=[self label:@"" style:UIFontTextStyleBody];
    [stack addArrangedSubview:_datasetLabel];
    _importButton=[self button:@"Importer / remplacer le ZIP" action:@selector(pickDataset) primary:YES];
    _exportButton=[self button:@"Exporter le ZIP" action:@selector(exportDataset) primary:NO];
    _deleteButton=[self button:@"Supprimer le ZIP" action:@selector(confirmDeleteDataset) primary:NO];
    _deleteButton.tintColor=UIColor.systemRedColor;
    [stack addArrangedSubview:_importButton];
    [stack addArrangedSubview:_exportButton];
    [stack addArrangedSubview:_deleteButton];
    [self refreshDataset];
    [self refreshModel];
}

- (void)closeStudio {
    if (!_busy) [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)setBusy:(BOOL)busy {
    _busy=busy;
    self.navigationController.modalInPresentation=busy;
    self.navigationItem.rightBarButtonItem.enabled=!busy;
    _imageButton.enabled=!busy;
    _importButton.enabled=!busy;
    _importModelButton.enabled=!busy;
    _getModelButton.enabled=!busy;
    [self refreshModel];
    if (busy) [_spinner startAnimating]; else [_spinner stopAnimating];
    [self refreshDataset];
}

- (void)refreshModel {
    NSURL *url=NeuralCurrentModelURL();
    _deleteModelButton.enabled=(!_busy && url!=nil);
    NSString *name=[NSUserDefaults.standardUserDefaults stringForKey:StudioModelNameKey];
    _modelLabel.text=url?[NSString stringWithFormat:@"Modèle actif : %@ • Core ML local",name ?: @"Modèle importé"]:@"Modèle actif : Apple Vision (généraliste)";
}

- (void)openModelDownload {
    if (_busy) return;
    NSURL *url=[NSURL URLWithString:@"https://ml-assets.apple.com/coreml/models/Image/ObjectDetection/YOLOv3Tiny/YOLOv3TinyFP16.mlmodel"];
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

- (void)pickModel { [self openPicker:StudioPickModel]; }

- (void)confirmDeleteModel {
    if (_busy || !NeuralCurrentModelURL()) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Revenir à Apple Vision ?" message:@"La copie compilée du modèle sera supprimée de Moonlight. Le fichier d’origine restera dans Fichiers." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Supprimer le modèle" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSURL *url=NeuralCurrentModelURL();
        self->_customModel=nil;
        NSError *error=nil;
        if (url && ![NSFileManager.defaultManager removeItemAtURL:url error:&error]) { [self showError:error]; return; }
        [NSUserDefaults.standardUserDefaults removeObjectForKey:StudioModelFileKey];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:StudioModelNameKey];
        self->_preview.image=nil;
        self->_preview.hidden=YES;
        self->_resultLabel.text=@"Aucune image analysée avec Apple Vision.";
        [self refreshModel];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)refreshDataset {
    NSURL *url=StudioCurrentDataset();
    _exportButton.enabled=(!_busy && url!=nil);
    _deleteButton.enabled=(!_busy && url!=nil);
    if (!url) {
        _datasetLabel.text=@"Aucun dataset importé.";
        return;
    }
    NSString *name=[NSUserDefaults.standardUserDefaults stringForKey:StudioDatasetNameKey] ?: @"Dataset.zip";
    NSNumber *size=nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
    _datasetLabel.text=[NSString stringWithFormat:@"%@\n%.1f Mio • stocké localement, annotations non vérifiées",name,size.doubleValue/(1024.0*1024.0)];
}

- (void)showError:(NSError *)error {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Neural Studio" message:error.localizedDescription ?: @"Une erreur est survenue." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    // A very fast failure can arrive while a picker is dismissing. The
    // persistent status labels also report the error in that case.
    if (!self.presentedViewController) [self presentViewController:alert animated:YES completion:nil];
}

- (void)openPicker:(StudioPickerPurpose)purpose {
    if (_busy || self.presentedViewController) return;
    _pickerPurpose=purpose;
    UIDocumentPickerViewController *picker=nil;
    if (purpose==StudioExportDataset) {
        NSURL *url=StudioCurrentDataset();
        if (!url) return;
        picker=[[UIDocumentPickerViewController alloc] initForExportingURLs:@[url] asCopy:YES];
    } else if (purpose==StudioPickModel) {
        NSMutableArray<UTType *> *types=[NSMutableArray array];
        for (NSString *ext in @[@"mlmodel",@"mlpackage"]) {
            UTType *type=[UTType typeWithFilenameExtension:ext];
            if (type) [types addObject:type];
        }
        // Some providers do not register the Core ML types. Also allow data or
        // packages, then enforce the extension and size before compilation.
        [types addObject:UTTypeData];
        UTType *package=[UTType typeWithIdentifier:@"com.apple.package"];
        if (package) [types addObject:package];
        picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    } else {
        UTType *type=purpose==StudioPickImage?UTTypeImage:[UTType typeWithIdentifier:@"public.zip-archive"];
        if (!type) { [self showError:StudioError(@"Type de fichier indisponible sur cet appareil.")]; return; }
        picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[type] asCopy:YES];
    }
    picker.delegate=self;
    picker.allowsMultipleSelection=NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)pickImage { [self openPicker:StudioPickImage]; }
- (void)pickDataset { [self openPicker:StudioPickDataset]; }
- (void)exportDataset { [self openPicker:StudioExportDataset]; }

- (void)confirmDeleteDataset {
    if (_busy || !StudioCurrentDataset()) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Supprimer le ZIP ?" message:@"La copie conservée dans Moonlight sera supprimée. Le fichier d’origine dans Fichiers ne sera pas modifié." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Supprimer" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSURL *url=StudioCurrentDataset();
        NSError *error=nil;
        if (url && ![NSFileManager.defaultManager removeItemAtURL:url error:&error]) { [self showError:error]; return; }
        [NSUserDefaults.standardUserDefaults removeObjectForKey:StudioDatasetFileKey];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:StudioDatasetNameKey];
        [self refreshDataset];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url=urls.firstObject;
    if (!url || _busy || _pickerPurpose==StudioExportDataset) return;
    StudioPickerPurpose purpose=_pickerPurpose;
    [self setBusy:YES];
    if (purpose==StudioPickModel) _modelLabel.text=@"Compilation et vérification du modèle…";
    if (purpose==StudioPickImage) {
        _preview.image=nil;
        _preview.hidden=YES;
        _resultLabel.text=@"Analyse de l’image en cours…";
    }
    // Hold the security scope across the worker operation. Copy-mode URLs may
    // be ordinary sandbox URLs, in which case starting the scope returns NO.
    BOOL security=[url startAccessingSecurityScopedResource];
    dispatch_async(_workQueue,^{
        @autoreleasepool {
            NSError *error=nil;
            if (purpose==StudioPickModel) {
                VNCoreMLModel *loaded=nil;
                NSURL *newURL=StudioCompileModel(url,&loaded,&error);
                if (security) [url stopAccessingSecurityScopedResource];
                dispatch_async(dispatch_get_main_queue(),^{
                    if (newURL && loaded) {
                        NSURL *old=NeuralCurrentModelURL();
                        self->_customModel=loaded;
                        [NSUserDefaults.standardUserDefaults setObject:newURL.lastPathComponent forKey:StudioModelFileKey];
                        [NSUserDefaults.standardUserDefaults setObject:url.lastPathComponent forKey:StudioModelNameKey];
                        if (old && ![old isEqual:newURL]) [NSFileManager.defaultManager removeItemAtURL:old error:NULL];
                        self->_preview.image=nil;
                        self->_preview.hidden=YES;
                        self->_resultLabel.text=@"Modèle chargé. Choisis une image pour le tester.";
                    }
                    [self setBusy:NO];
                    if (!newURL || !loaded) {
                        self->_modelLabel.text=[self->_modelLabel.text stringByAppendingFormat:@"\nImport impossible : %@",error.localizedDescription ?: @"Erreur inconnue."];
                        [self showError:error];
                    }
                });
                return;
            }
            if (purpose==StudioPickDataset) {
                NSURL *newURL=StudioCopyZIP(url,&error);
                if (security) [url stopAccessingSecurityScopedResource];
                dispatch_async(dispatch_get_main_queue(),^{
                    if (newURL) {
                        NSURL *old=StudioCurrentDataset();
                        [NSUserDefaults.standardUserDefaults setObject:newURL.lastPathComponent forKey:StudioDatasetFileKey];
                        [NSUserDefaults.standardUserDefaults setObject:url.lastPathComponent forKey:StudioDatasetNameKey];
                        if (old && ![old isEqual:newURL]) [NSFileManager.defaultManager removeItemAtURL:old error:NULL];
                    }
                    [self setBusy:NO];
                    if (!newURL) {
                        self->_datasetLabel.text=[self->_datasetLabel.text stringByAppendingFormat:@"\nImport impossible : %@",error.localizedDescription ?: @"Erreur inconnue."];
                        [self showError:error];
                    }
                });
                return;
            }

            CGImageRef pixels=StudioReadImage(url,&error);
            if (security) [url stopAccessingSecurityScopedResource];
            UIImage *image=nil;
            NSArray<VNDetectedObjectObservation *> *observations=@[];
            BOOL custom=NeuralCurrentModelURL()!=nil;
            NSString *modelName=custom?([NSUserDefaults.standardUserDefaults stringForKey:StudioModelNameKey] ?: @"Core ML"):@"Apple Vision";
            double ms=0;
            if (pixels) {
                image=[UIImage imageWithCGImage:pixels];
                VNImageRequestHandler *handler=[[VNImageRequestHandler alloc] initWithCGImage:pixels options:@{}];
                if (custom) {
                    VNCoreMLModel *model=self->_customModel;
                    if (!model) model=NeuralLoadCoreML(NeuralCurrentModelURL(),&error);
                    if (model) {
                        // Only manually imported, still images are processed here.
                        self->_customModel=model;
                        VNCoreMLRequest *request=NeuralObjectRequest(model);
                        NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
                        BOOL ok=[handler performRequests:@[request] error:&error];
                        ms=(NSProcessInfo.processInfo.systemUptime-start)*1000.0;
                        if (ok) {
                            NSMutableArray<VNDetectedObjectObservation *> *humans=[NSMutableArray array];
                            for (id result in request.results) {
                                if (![result isKindOfClass:VNRecognizedObjectObservation.class]) {
                                    error=StudioError(@"Ce modèle ne produit pas de résultats d’objets Vision compatibles.");
                                    break;
                                }
                                if (StudioHumanClass(result)) [humans addObject:result];
                            }
                            if (!error) observations=humans;
                        } else if (!error) error=StudioError(@"Échec de l’analyse Core ML.");
                    } else if (!error) error=StudioError(@"Impossible de charger le modèle importé.");
                } else {
                    VNDetectHumanRectanglesRequest *request=[[VNDetectHumanRectanglesRequest alloc] init];
                    request.upperBodyOnly=YES;
                    NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
                    if ([handler performRequests:@[request] error:&error]) observations=request.results ?: @[];
                    else if (!error) error=StudioError(@"Le modèle Vision n’a pas pu analyser l’image.");
                    ms=(NSProcessInfo.processInfo.systemUptime-start)*1000.0;
                }
                CGImageRelease(pixels);
            }
            dispatch_async(dispatch_get_main_queue(),^{
                [self setBusy:NO];
                if (error || !image) {
                    self->_resultLabel.text=[NSString stringWithFormat:@"Analyse non terminée : %@",error.localizedDescription ?: @"Image indisponible."];
                    [self showError:error ?: StudioError(@"Image indisponible.")];
                    return;
                }
                self->_preview.image=StudioRenderResult(image,observations);
                self->_preview.hidden=NO;
                self->_resultLabel.text=[NSString stringWithFormat:@"%@ • %lu forme(s) reconnue(s) • %.1f ms\nRésultat sur cette image seulement ; les personnages stylisés peuvent ne pas être reconnus.",modelName,(unsigned long)observations.count,ms];
            });
        }
    });
}
@end
