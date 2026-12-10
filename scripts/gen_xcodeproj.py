"""Writes SciRoo.xcodeproj: the app, its unit tests (SciRooTests) and UI tests (SciRooUITests).

Folders are synchronized groups, so source files never need listing here; run this only to
change targets, build settings or schemes:

    python3 scripts/gen_xcodeproj.py            # rewrites SciRoo.xcodeproj
    python3 scripts/gen_xcodeproj.py OUT_DIR    # writes elsewhere (to compare)

Schemes: "SciRoo" builds and runs the app and its unit tests (CI's fast job); "SciRooE2E" adds
the UI tests, for the end-to-end job.
"""
import hashlib, os, sys
out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "SciRoo.xcodeproj")
for sub in ("xcshareddata/xcschemes", "project.xcworkspace"):
    os.makedirs(os.path.join(out_dir, sub), exist_ok=True)

def oid(name):
    return hashlib.md5(name.encode()).hexdigest()[:24].upper()

I = {k: oid("SciRoo." + k) for k in [
    "project", "mainGroup", "productsGroup", "appGroup", "testsGroup", "appException",
    "appProduct", "testProduct", "appTarget", "testTarget",
    "appSources", "appFrameworks", "appResources", "testSources", "testFrameworks", "testResources",
    "proxy", "dependency", "projectConfigs", "appConfigs", "testConfigs",
    "projectDebug", "projectRelease", "appDebug", "appRelease", "testDebug", "testRelease",
    "uiTestsGroup", "uiTestProduct", "uiTestTarget", "uiTestSources", "uiTestFrameworks", "uiTestResources",
    "uiProxy", "uiDependency", "uiTestConfigs", "uiTestDebug", "uiTestRelease",
    "libassPackage", "libassProduct", "libassBuildFile"]}

# libass, the subtitle renderer mpv, VLC and the web players (JASSUB) use, with FreeType, FriBidi
# and HarfBuzz, as prebuilt XCFrameworks (swift-libass): ASS subtitles drawn as written
LIBASS_URL = "https://github.com/mihai8804858/swift-libass"
LIBASS_VERSION = "1.5.0"

BUNDLE_ID = "dev.sciroo.SciRoo"

def settings(d, indent=4):
    pad = "\t" * indent
    lines = []
    for k in sorted(d):
        v = d[k]
        if isinstance(v, list):
            lines.append(f"{pad}{k} = (")
            for item in v:
                lines.append(f"{pad}\t{q(item)},")
            lines.append(f"{pad});")
        else:
            lines.append(f"{pad}{k} = {q(v)};")
    return "\n".join(lines)

def q(v):
    v = str(v)
    import re
    if re.fullmatch(r"[A-Za-z0-9_./]+", v) and v != "":
        return v
    return '"' + v.replace('\\', '\\\\').replace('"', '\\"') + '"'

project_common = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS": "YES",
    "CLANG_ANALYZER_NONNULL": "YES",
    "CLANG_ANALYZER_NUMBER_OBJECT_CONVERSION": "YES_AGGRESSIVE",
    "CLANG_CXX_LANGUAGE_STANDARD": "gnu++20",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CLANG_ENABLE_OBJC_WEAK": "YES",
    "CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING": "YES",
    "CLANG_WARN_BOOL_CONVERSION": "YES",
    "CLANG_WARN_COMMA": "YES",
    "CLANG_WARN_CONSTANT_CONVERSION": "YES",
    "CLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS": "YES",
    "CLANG_WARN_DIRECT_OBJC_ISA_USAGE": "YES_ERROR",
    "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES",
    "CLANG_WARN_EMPTY_BODY": "YES",
    "CLANG_WARN_ENUM_CONVERSION": "YES",
    "CLANG_WARN_INFINITE_RECURSION": "YES",
    "CLANG_WARN_INT_CONVERSION": "YES",
    "CLANG_WARN_NON_LITERAL_NULL_CONVERSION": "YES",
    "CLANG_WARN_OBJC_IMPLICIT_RETAIN_SELF": "YES",
    "CLANG_WARN_OBJC_LITERAL_CONVERSION": "YES",
    "CLANG_WARN_OBJC_ROOT_CLASS": "YES_ERROR",
    "CLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER": "YES",
    "CLANG_WARN_RANGE_LOOP_ANALYSIS": "YES",
    "CLANG_WARN_STRICT_PROTOTYPES": "YES",
    "CLANG_WARN_SUSPICIOUS_MOVE": "YES",
    "CLANG_WARN_UNGUARDED_AVAILABILITY": "YES_AGGRESSIVE",
    "CLANG_WARN_UNREACHABLE_CODE": "YES",
    "CLANG_WARN__DUPLICATE_METHOD_MATCH": "YES",
    "COPY_PHASE_STRIP": "NO",
    "DEAD_CODE_STRIPPING": "YES",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "GCC_WARN_64_TO_32_BIT_CONVERSION": "YES",
    "GCC_WARN_ABOUT_RETURN_TYPE": "YES_ERROR",
    "GCC_WARN_UNDECLARED_SELECTOR": "YES",
    "GCC_WARN_UNINITIALIZED_AUTOS": "YES_AGGRESSIVE",
    "GCC_WARN_UNUSED_FUNCTION": "YES",
    "GCC_WARN_UNUSED_VARIABLE": "YES",
    # iPhone Duo ships with iOS 27.1, where ArrangementView, ReservedRegion,
    # toolbarVerticalBehavior and overlayArrangementZIndex first appear.
    "IPHONEOS_DEPLOYMENT_TARGET": "27.1",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
    "MTL_FAST_MATH": "YES",
    "SDKROOT": "iphoneos",
    "STRING_CATALOG_GENERATE_SYMBOLS": "YES",
    "SWIFT_VERSION": "6.0",
}
project_debug = dict(project_common, **{
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_TESTABILITY": "YES",
    "GCC_DYNAMIC_NO_PIC": "NO",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
})
project_release = dict(project_common, **{
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "MTL_ENABLE_DEBUG_INFO": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "SWIFT_OPTIMIZATION_LEVEL": "-O",
    "VALIDATE_PRODUCT": "YES",
})

concurrency = {
    "SWIFT_APPROACHABLE_CONCURRENCY": "YES",
    "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
    "SWIFT_STRICT_CONCURRENCY": "complete",
}

app = dict(concurrency, **{
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "DEVELOPMENT_TEAM": "",
    "ENABLE_PREVIEWS": "YES",
    "GENERATE_INFOPLIST_FILE": "YES",
    "INFOPLIST_FILE": "SciRoo/Info.plist",
    "INFOPLIST_KEY_CFBundleDisplayName": "SciRoo",
    "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.entertainment",
    "INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents": "YES",
    "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone": "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
    "MARKETING_VERSION": "1.0",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "SUPPORTS_MACCATALYST": "NO",
    "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
    "SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD": "NO",
    "SWIFT_EMIT_LOC_STRINGS": "YES",
    "TARGETED_DEVICE_FAMILY": "1",
})
tests = dict(concurrency, **{
    "BUNDLE_LOADER": "$(TEST_HOST)",
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "DEVELOPMENT_TEAM": "",
    "GENERATE_INFOPLIST_FILE": "YES",
    "MARKETING_VERSION": "1.0",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + "Tests",
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "SWIFT_EMIT_LOC_STRINGS": "NO",
    "TARGETED_DEVICE_FAMILY": "1",
    "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/SciRoo.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/SciRoo",
})

# like Xcode's UI test template: nonisolated by default, with @MainActor test methods
ui_tests = dict({k: v for k, v in concurrency.items() if k != "SWIFT_DEFAULT_ACTOR_ISOLATION"}, **{
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "DEVELOPMENT_TEAM": "",
    "GENERATE_INFOPLIST_FILE": "YES",
    "MARKETING_VERSION": "1.0",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + "UITests",
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "SWIFT_EMIT_LOC_STRINGS": "NO",
    "TARGETED_DEVICE_FAMILY": "1",
    "TEST_TARGET_NAME": "SciRoo",
})

def config(key, name, d):
    return f"""\t\t{I[key]} /* {name} */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{settings(d)}
\t\t\t}};
\t\t\tname = {name};
\t\t}};"""

def phase(key, isa, name, files=""):
    return f"""\t\t{I[key]} /* {name} */ = {{
\t\t\tisa = {isa};
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{files}\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};"""

def configlist(key, comment, debug, release):
    return f"""\t\t{I[key]} /* Build configuration list for {comment} */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{I[debug]} /* Debug */,
\t\t\t\t{I[release]} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};"""

LIBASS_IN_FRAMEWORKS = f"\t\t\t\t{I['libassBuildFile']} /* SwiftLibass in Frameworks */,\n"

pbx = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 77;
\tobjects = {{

/* Begin PBXBuildFile section */
\t\t{I['libassBuildFile']} /* SwiftLibass in Frameworks */ = {{isa = PBXBuildFile; productRef = {I['libassProduct']} /* SwiftLibass */; }};
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
\t\t{I['proxy']} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {I['project']} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {I['appTarget']};
\t\t\tremoteInfo = SciRoo;
\t\t}};
\t\t{I['uiProxy']} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {I['project']} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {I['appTarget']};
\t\t\tremoteInfo = SciRoo;
\t\t}};
/* End PBXContainerItemProxy section */

/* Begin PBXFileReference section */
\t\t{I['appProduct']} /* SciRoo.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = SciRoo.app; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I['testProduct']} /* SciRooTests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = SciRooTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I['uiTestProduct']} /* SciRooUITests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = SciRooUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};
/* End PBXFileReference section */

/* Begin PBXFileSystemSynchronizedBuildFileExceptionSet section */
\t\t{I['appException']} /* Exceptions for "SciRoo" folder in "SciRoo" target */ = {{
\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;
\t\t\tmembershipExceptions = (
\t\t\t\tInfo.plist,
\t\t\t);
\t\t\ttarget = {I['appTarget']} /* SciRoo */;
\t\t}};
/* End PBXFileSystemSynchronizedBuildFileExceptionSet section */

/* Begin PBXFileSystemSynchronizedRootGroup section */
\t\t{I['appGroup']} /* SciRoo */ = {{
\t\t\tisa = PBXFileSystemSynchronizedRootGroup;
\t\t\texceptions = (
\t\t\t\t{I['appException']} /* Exceptions for "SciRoo" folder in "SciRoo" target */,
\t\t\t);
\t\t\tpath = SciRoo;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{I['testsGroup']} /* SciRooTests */ = {{
\t\t\tisa = PBXFileSystemSynchronizedRootGroup;
\t\t\tpath = SciRooTests;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{I['uiTestsGroup']} /* SciRooUITests */ = {{
\t\t\tisa = PBXFileSystemSynchronizedRootGroup;
\t\t\tpath = SciRooUITests;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXFileSystemSynchronizedRootGroup section */

/* Begin PBXFrameworksBuildPhase section */
{phase('appFrameworks', 'PBXFrameworksBuildPhase', 'Frameworks', LIBASS_IN_FRAMEWORKS)}
{phase('testFrameworks', 'PBXFrameworksBuildPhase', 'Frameworks')}
{phase('uiTestFrameworks', 'PBXFrameworksBuildPhase', 'Frameworks')}
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{I['mainGroup']} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{I['appGroup']} /* SciRoo */,
\t\t\t\t{I['testsGroup']} /* SciRooTests */,
\t\t\t\t{I['uiTestsGroup']} /* SciRooUITests */,
\t\t\t\t{I['productsGroup']} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{I['productsGroup']} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{I['appProduct']} /* SciRoo.app */,
\t\t\t\t{I['testProduct']} /* SciRooTests.xctest */,
\t\t\t\t{I['uiTestProduct']} /* SciRooUITests.xctest */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{I['appTarget']} /* SciRoo */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I['appConfigs']} /* Build configuration list for PBXNativeTarget "SciRoo" */;
\t\t\tbuildPhases = (
\t\t\t\t{I['appSources']} /* Sources */,
\t\t\t\t{I['appFrameworks']} /* Frameworks */,
\t\t\t\t{I['appResources']} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{I['appGroup']} /* SciRoo */,
\t\t\t);
\t\t\tname = SciRoo;
\t\t\tpackageProductDependencies = (
\t\t\t\t{I['libassProduct']} /* SwiftLibass */,
\t\t\t);
\t\t\tproductName = SciRoo;
\t\t\tproductReference = {I['appProduct']} /* SciRoo.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
\t\t{I['testTarget']} /* SciRooTests */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I['testConfigs']} /* Build configuration list for PBXNativeTarget "SciRooTests" */;
\t\t\tbuildPhases = (
\t\t\t\t{I['testSources']} /* Sources */,
\t\t\t\t{I['testFrameworks']} /* Frameworks */,
\t\t\t\t{I['testResources']} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{I['dependency']} /* PBXTargetDependency */,
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{I['testsGroup']} /* SciRooTests */,
\t\t\t);
\t\t\tname = SciRooTests;
\t\t\tpackageProductDependencies = (
\t\t\t);
\t\t\tproductName = SciRooTests;
\t\t\tproductReference = {I['testProduct']} /* SciRooTests.xctest */;
\t\t\tproductType = "com.apple.product-type.bundle.unit-test";
\t\t}};
\t\t{I['uiTestTarget']} /* SciRooUITests */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I['uiTestConfigs']} /* Build configuration list for PBXNativeTarget "SciRooUITests" */;
\t\t\tbuildPhases = (
\t\t\t\t{I['uiTestSources']} /* Sources */,
\t\t\t\t{I['uiTestFrameworks']} /* Frameworks */,
\t\t\t\t{I['uiTestResources']} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{I['uiDependency']} /* PBXTargetDependency */,
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{I['uiTestsGroup']} /* SciRooUITests */,
\t\t\t);
\t\t\tname = SciRooUITests;
\t\t\tpackageProductDependencies = (
\t\t\t);
\t\t\tproductName = SciRooUITests;
\t\t\tproductReference = {I['uiTestProduct']} /* SciRooUITests.xctest */;
\t\t\tproductType = "com.apple.product-type.bundle.ui-testing";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{I['project']} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 2720;
\t\t\t\tLastUpgradeCheck = 2720;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{I['appTarget']} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 27.2;
\t\t\t\t\t}};
\t\t\t\t\t{I['testTarget']} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 27.2;
\t\t\t\t\t\tTestTargetID = {I['appTarget']};
\t\t\t\t\t}};
\t\t\t\t\t{I['uiTestTarget']} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 27.2;
\t\t\t\t\t\tTestTargetID = {I['appTarget']};
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {I['projectConfigs']} /* Build configuration list for PBXProject "SciRoo" */;
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {I['mainGroup']};
\t\t\tminimizedProjectReferenceProxies = 1;
\t\t\tpackageReferences = (
\t\t\t\t{I['libassPackage']} /* XCRemoteSwiftPackageReference "swift-libass" */,
\t\t\t);
\t\t\tpreferredProjectObjectVersion = 77;
\t\t\tproductRefGroup = {I['productsGroup']} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{I['appTarget']} /* SciRoo */,
\t\t\t\t{I['testTarget']} /* SciRooTests */,
\t\t\t\t{I['uiTestTarget']} /* SciRooUITests */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
{phase('appResources', 'PBXResourcesBuildPhase', 'Resources')}
{phase('testResources', 'PBXResourcesBuildPhase', 'Resources')}
{phase('uiTestResources', 'PBXResourcesBuildPhase', 'Resources')}
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
{phase('appSources', 'PBXSourcesBuildPhase', 'Sources')}
{phase('testSources', 'PBXSourcesBuildPhase', 'Sources')}
{phase('uiTestSources', 'PBXSourcesBuildPhase', 'Sources')}
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
\t\t{I['dependency']} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {I['appTarget']} /* SciRoo */;
\t\t\ttargetProxy = {I['proxy']} /* PBXContainerItemProxy */;
\t\t}};
\t\t{I['uiDependency']} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {I['appTarget']} /* SciRoo */;
\t\t\ttargetProxy = {I['uiProxy']} /* PBXContainerItemProxy */;
\t\t}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
{config('projectDebug', 'Debug', project_debug)}
{config('projectRelease', 'Release', project_release)}
{config('appDebug', 'Debug', app)}
{config('appRelease', 'Release', app)}
{config('testDebug', 'Debug', tests)}
{config('testRelease', 'Release', tests)}
{config('uiTestDebug', 'Debug', ui_tests)}
{config('uiTestRelease', 'Release', ui_tests)}
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
{configlist('projectConfigs', 'PBXProject "SciRoo"', 'projectDebug', 'projectRelease')}
{configlist('appConfigs', 'PBXNativeTarget "SciRoo"', 'appDebug', 'appRelease')}
{configlist('testConfigs', 'PBXNativeTarget "SciRooTests"', 'testDebug', 'testRelease')}
{configlist('uiTestConfigs', 'PBXNativeTarget "SciRooUITests"', 'uiTestDebug', 'uiTestRelease')}
/* End XCConfigurationList section */

/* Begin XCRemoteSwiftPackageReference section */
\t\t{I['libassPackage']} /* XCRemoteSwiftPackageReference "swift-libass" */ = {{
\t\t\tisa = XCRemoteSwiftPackageReference;
\t\t\trepositoryURL = "{LIBASS_URL}";
\t\t\trequirement = {{
\t\t\t\tkind = exactVersion;
\t\t\t\tversion = {LIBASS_VERSION};
\t\t\t}};
\t\t}};
/* End XCRemoteSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
\t\t{I['libassProduct']} /* SwiftLibass */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = {I['libassPackage']} /* XCRemoteSwiftPackageReference "swift-libass" */;
\t\t\tproductName = SwiftLibass;
\t\t}};
/* End XCSwiftPackageProductDependency section */
\t}};
\trootObject = {I['project']} /* Project object */;
}}
"""
open(f"{out_dir}/project.pbxproj", "w").write(pbx)

scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "2720"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES"
      buildArchitectures = "Automatic">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{I['appTarget']}"
               BuildableName = "SciRoo.app"
               BlueprintName = "SciRoo"
               ReferencedContainer = "container:SciRoo.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES"
      shouldAutocreateTestPlan = "YES">
      <Testables>
         <TestableReference
            skipped = "NO"
            parallelizable = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{I['testTarget']}"
               BuildableName = "SciRooTests.xctest"
               BlueprintName = "SciRooTests"
               ReferencedContainer = "container:SciRoo.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{I['appTarget']}"
            BuildableName = "SciRoo.app"
            BlueprintName = "SciRoo"
            ReferencedContainer = "container:SciRoo.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{I['appTarget']}"
            BuildableName = "SciRoo.app"
            BlueprintName = "SciRoo"
            ReferencedContainer = "container:SciRoo.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
open(f"{out_dir}/xcshareddata/xcschemes/SciRoo.xcscheme", "w").write(scheme)

# SciRooE2E: the unit tests (live suites share sites, so not in parallel) and the UI tests
ui_testable = f"""         <TestableReference
            skipped = "NO"
            parallelizable = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{I['uiTestTarget']}"
               BuildableName = "SciRooUITests.xctest"
               BlueprintName = "SciRooUITests"
               ReferencedContainer = "container:SciRoo.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>"""
e2e = scheme.replace('parallelizable = "YES"', 'parallelizable = "NO"').replace("      </Testables>", ui_testable, 1)
assert e2e != scheme
open(f"{out_dir}/xcshareddata/xcschemes/SciRooE2E.xcscheme", "w").write(e2e)

ws = """<?xml version="1.0" encoding="UTF-8"?>
<Workspace
   version = "1.0">
   <FileRef
      location = "self:">
   </FileRef>
</Workspace>
"""
open(f"{out_dir}/project.xcworkspace/contents.xcworkspacedata", "w").write(ws)
print("ok", I['appTarget'], I['testTarget'])
