from pathlib import Path
import hashlib
def uid(key): return hashlib.sha256(key.encode()).hexdigest()[:24].upper()
out=[]
def obj(key, props):
    out.append(f'        {uid(key)} = {{ {props} }};')
    return uid(key)
def array(*values): return '('+', '.join(values)+',)' if values else '()'
sources=[]; files=[]
for file in sorted(Path('ModelYDash').glob('*.swift')):
    name=file.name
    files.append(obj('file:'+name,'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = '+name+'; sourceTree = "<group>";'))
    sources.append(obj('build:'+name,'isa = PBXBuildFile; fileRef = '+files[-1]+';'))
app=obj('app','isa = PBXFileReference; explicitFileType = wrapper.application; path = ModelYDash.app; sourceTree = BUILT_PRODUCTS_DIR;')
group=obj('files',f'isa = PBXGroup; children = {array(*files)}; path = ModelYDash; sourceTree = "<group>";')
prods=obj('products',f'isa = PBXGroup; children = {array(app)}; name = Products; sourceTree = "<group>";')
root=obj('root',f'isa = PBXGroup; children = {array(group, prods)}; sourceTree = "<group>";')
pkg=obj('pkg','isa = XCLocalSwiftPackageReference; relativePath = Vendor/TeslaBLEKeyKit;')
dep=obj('dep',f'isa = XCSwiftPackageProductDependency; package = {pkg}; productName = TeslaBLEKeyKit;')
fbuild=obj('lib','isa = PBXBuildFile; productRef = '+dep+';')
sphase=obj('sources',f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = {array(*sources)}; runOnlyForDeploymentPostprocessing = 0;')
fphase=obj('frameworks',f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = {array(fbuild)}; runOnlyForDeploymentPostprocessing = 0;')
rphase=obj('resources','isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
for typ in ['project','target']:
    configs=[]
    for name in ['Debug','Release']:
        settings='IPHONEOS_DEPLOYMENT_TARGET = 15.0; SDKROOT = iphoneos; SWIFT_VERSION = 5.0;'
        if name=='Debug':
            settings+=' SWIFT_OPTIMIZATION_LEVEL = "-Onone"; SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;'
        if typ=='target':
            settings+=''' CODE_SIGN_STYLE = Automatic; DEVELOPMENT_TEAM = ""; PRODUCT_BUNDLE_IDENTIFIER = com.modelydash.monitor;
            PRODUCT_NAME = ModelYDash; TARGETED_DEVICE_FAMILY = 1; SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
            MARKETING_VERSION = 0.1; CURRENT_PROJECT_VERSION = 1; GENERATE_INFOPLIST_FILE = YES;
            INFOPLIST_KEY_CFBundleDisplayName = "Model Y 儀表"; INFOPLIST_KEY_UILaunchScreen_Generation = YES;
            INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;
            INFOPLIST_KEY_NS BluetoothAlwaysUsageDescription = "";'''.replace('INFOPLIST_KEY_NS BluetoothAlwaysUsageDescription = "";','INFOPLIST_KEY_NSBluetoothAlwaysUsageDescription = "用於讀取你授權的 Model Y 即時車況。";')+''' 
            INFOPLIST_KEY_UISupportedInterfaceOrientations = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";'''
        configs.append(obj(typ+name,f'isa = XCBuildConfiguration; buildSettings = {{ {settings} }}; name = {name};'))
    obj(typ+'config',f'isa = XCConfigurationList; buildConfigurations = {array(*configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
target=obj('target',f'isa = PBXNativeTarget; buildConfigurationList = {uid("targetconfig")}; buildPhases = {array(sphase, fphase, rphase)}; buildRules = (); dependencies = (); name = ModelYDash; packageProductDependencies = {array(dep)}; productName = ModelYDash; productReference = {app}; productType = "com.apple.product-type.application";')
project=obj('project',f'isa = PBXProject; attributes = {{ LastSwiftUpdateCheck = 2600; LastUpgradeCheck = 2600; }}; buildConfigurationList = {uid("projectconfig")}; compatibilityVersion = "Xcode 14.0"; developmentRegion = "zh-Hant"; hasScannedForEncodings = 0; knownRegions = ("zh-Hant", en, Base,); mainGroup = {root}; packageReferences = {array(pkg)}; productRefGroup = {prods}; projectDirPath = ""; projectRoot = ""; targets = {array(target)};')
projectpath=Path('ModelYDash.xcodeproj')
(projectpath/'project.pbxproj').write_text('// !$*UTF8*$!\n{\n    archiveVersion = 1; classes = {}; objectVersion = 56;\n    objects = {\n'+'\n'.join(out)+'\n    };\n    rootObject = '+project+';\n}\n')
ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="ModelYDash.app" BlueprintName="ModelYDash" ReferencedContainer="container:ModelYDash.xcodeproj"/>'
(projectpath/'xcshareddata/xcschemes/ModelYDash.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref}</BuildActionEntry></BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug"/>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
