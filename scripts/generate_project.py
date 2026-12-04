#!/usr/bin/env python3
"""Regenerate the dependency-free Xcode project after adding Swift sources."""
from pathlib import Path
import hashlib
import json

ROOT = Path(__file__).resolve().parents[1]


def uid(identity):
    return hashlib.sha1(identity.encode()).hexdigest()[:24].upper()


class Ref(str):
    pass


objects = {}


def obj(identity, isa, **values):
    ident = uid(identity)
    objects[ident] = {"isa": Ref(isa), **values}
    return Ref(ident)


def buildfile(identity, ref):
    return obj("build:" + identity, "PBXBuildFile", fileRef=ref)


app_sources, test_sources, resource_builds = [], [], []


def source_group(folder, base):
    children = []
    for path in sorted(folder.iterdir(), key=lambda p: (p.is_file(), p.name)):
        if path.is_dir() and path.suffix != ".xcassets":
            children.append(source_group(path, base))
            continue
        relative = str(path.relative_to(ROOT))
        filetype = {
            ".swift": "sourcecode.swift", ".plist": "text.plist.xml",
            ".xcprivacy": "text.xml", ".xcassets": "folder.assetcatalog",
        }.get(path.suffix, "text")
        ref = obj("file:" + relative, "PBXFileReference", lastKnownFileType=Ref(filetype), path=path.name, sourceTree="<group>")
        children.append(ref)
        if path.suffix == ".swift":
            (test_sources if base == "tests" else app_sources).append(buildfile(relative, ref))
        elif path.suffix in (".xcprivacy", ".xcassets"):
            resource_builds.append(buildfile(relative, ref))
    return obj("group:" + str(folder.relative_to(ROOT)), "PBXGroup", children=children, path=folder.name, sourceTree="<group>")


appgroup = source_group(ROOT / "LumaCamera", "app")
testgroup = source_group(ROOT / "LumaCameraTests", "tests")
app_product = obj("product:app", "PBXFileReference", explicitFileType=Ref("wrapper.application"), includeInIndex=0, path="LumaCamera.app", sourceTree="BUILT_PRODUCTS_DIR")
test_product = obj("product:test", "PBXFileReference", explicitFileType=Ref("wrapper.cfbundle"), includeInIndex=0, path="LumaCameraTests.xctest", sourceTree="BUILT_PRODUCTS_DIR")
products = obj("products", "PBXGroup", children=[app_product, test_product], name="Products", sourceTree="<group>")
maingroup = obj("main", "PBXGroup", children=[appgroup, testgroup, products], sourceTree="<group>")
appsource = obj("app:sources", "PBXSourcesBuildPhase", buildActionMask=2147483647, files=app_sources, runOnlyForDeploymentPostprocessing=0)
testsource = obj("test:sources", "PBXSourcesBuildPhase", buildActionMask=2147483647, files=test_sources, runOnlyForDeploymentPostprocessing=0)
appresources = obj("app:resources", "PBXResourcesBuildPhase", buildActionMask=2147483647, files=resource_builds, runOnlyForDeploymentPostprocessing=0)
appfw = obj("app:frameworks", "PBXFrameworksBuildPhase", buildActionMask=2147483647, files=[], runOnlyForDeploymentPostprocessing=0)
testfw = obj("test:frameworks", "PBXFrameworksBuildPhase", buildActionMask=2147483647, files=[], runOnlyForDeploymentPostprocessing=0)

common = {
    "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": "26.0", "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0",
    "SWIFT_STRICT_CONCURRENCY": "complete", "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
}
app_settings = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1", "DEVELOPMENT_TEAM": "", "GENERATE_INFOPLIST_FILE": "NO",
    "INFOPLIST_FILE": "LumaCamera/Resources/Info.plist", "MARKETING_VERSION": "0.1.0",
    "PRODUCT_BUNDLE_IDENTIFIER": "com.example.LumaCamera", "PRODUCT_NAME": "$(TARGET_NAME)",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator", "SUPPORTS_MACCATALYST": "NO",
    "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO", "SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD": "NO",
    "TARGETED_DEVICE_FAMILY": "1", "SWIFT_EMIT_LOC_STRINGS": "YES", "ENABLE_PREVIEWS": "YES",
}
test_settings = {
    "CODE_SIGN_STYLE": "Automatic", "DEVELOPMENT_TEAM": "", "GENERATE_INFOPLIST_FILE": "YES",
    "PRODUCT_BUNDLE_IDENTIFIER": "com.example.LumaCameraTests", "PRODUCT_NAME": "$(TARGET_NAME)",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator", "TARGETED_DEVICE_FAMILY": "1",
    "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/LumaCamera.app/LumaCamera", "BUNDLE_LOADER": "$(TEST_HOST)",
}


def configs(identity, base):
    values = []
    for config in ("Debug", "Release"):
        settings = dict(base)
        if identity == "project":
            settings.update({
                "SWIFT_OPTIMIZATION_LEVEL": "-Onone" if config == "Debug" else "-O",
                "DEBUG_INFORMATION_FORMAT": "dwarf" if config == "Debug" else "dwarf-with-dsym",
                "ENABLE_TESTABILITY": "YES" if config == "Debug" else "NO",
            })
            if config == "Debug":
                settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG $(inherited)"
            else:
                settings["SWIFT_COMPILATION_MODE"] = "wholemodule"
        values.append(obj(identity + ":" + config, "XCBuildConfiguration", buildSettings=settings, name=config))
    return obj(identity + ":configs", "XCConfigurationList", buildConfigurations=values, defaultConfigurationIsVisible=0, defaultConfigurationName="Release")


pconfigs = configs("project", common)
aconfigs = configs("app", app_settings)
tconfigs = configs("test", test_settings)
appid, testid, projectid = Ref(uid("target:app")), Ref(uid("target:test")), Ref(uid("project"))
proxy = obj("test:proxy", "PBXContainerItemProxy", containerPortal=projectid, proxyType=1, remoteGlobalIDString=appid, remoteInfo="LumaCamera")
dependency = obj("test:dependency", "PBXTargetDependency", target=appid, targetProxy=proxy)
obj("target:app", "PBXNativeTarget", buildConfigurationList=aconfigs, buildPhases=[appsource, appfw, appresources], buildRules=[], dependencies=[], name="LumaCamera", productName="LumaCamera", productReference=app_product, productType="com.apple.product-type.application")
obj("target:test", "PBXNativeTarget", buildConfigurationList=tconfigs, buildPhases=[testsource, testfw], buildRules=[], dependencies=[dependency], name="LumaCameraTests", productName="LumaCameraTests", productReference=test_product, productType="com.apple.product-type.bundle.unit-test")
obj("project", "PBXProject", attributes={
    "BuildIndependentTargetsInParallel": "YES", "LastUpgradeCheck": "2600",
    "TargetAttributes": {appid: {"CreatedOnToolsVersion": "26.0"}, testid: {"CreatedOnToolsVersion": "26.0", "TestTargetID": appid}},
}, buildConfigurationList=pconfigs, compatibilityVersion="Xcode 14.0", developmentRegion="zh-Hans", hasScannedForEncodings=0, knownRegions=["en", "zh-Hans", "Base"], mainGroup=maingroup, productRefGroup=products, projectDirPath="", projectRoot="", targets=[appid, testid])


def emit(value, level=0):
    if isinstance(value, Ref):
        return str(value)
    if isinstance(value, int):
        return str(value)
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if isinstance(value, list):
        return "(" + ",".join(emit(v, level + 1) for v in value) + ("," if value else "") + ")"
    if isinstance(value, dict):
        return "{\n" + "".join("\t" * (level + 1) + json.dumps(k, ensure_ascii=False) + " = " + emit(v, level + 1) + ";\n" for k, v in value.items()) + "\t" * level + "}"
    raise TypeError(value)


project = {"archiveVersion": 1, "classes": {}, "objectVersion": 56, "objects": objects, "rootObject": projectid}
(ROOT / "LumaCamera.xcodeproj/project.pbxproj").write_text("// !$*UTF8*$!\n" + emit(project) + "\n")


def reference(ident, name, product):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ident}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:LumaCamera.xcodeproj"/>'


appref = reference(appid, "LumaCamera", "LumaCamera.app")
testref = reference(testid, "LumaCameraTests", "LumaCameraTests.xctest")
scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
    <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{appref}</BuildActionEntry>
    <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{testref}</BuildActionEntry>
  </BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{testref}</TestableReference></Testables></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{appref}</BuildableProductRunnable></LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugServiceExtension="internal"><BuildableProductRunnable runnableDebuggingMode="0">{appref}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
scheme_path = ROOT / "LumaCamera.xcodeproj/xcshareddata/xcschemes/LumaCamera.xcscheme"
scheme_path.parent.mkdir(parents=True, exist_ok=True)
scheme_path.write_text(scheme)
print(f"Generated project: {len(app_sources)} app sources, {len(test_sources)} test sources, {len(objects)} objects.")
