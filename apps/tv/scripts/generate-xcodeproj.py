#!/usr/bin/env python3
"""Write a committed Xcode project for the tvOS app, Top Shelf extension and unit tests."""
from __future__ import annotations

import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJ = ROOT / "LandscapeLogicsTV.xcodeproj"


def xid(name: str) -> str:
    return hashlib.sha1(name.encode()).hexdigest()[:24].upper()


def collect(rel: str, suffixes: tuple[str, ...]) -> list[str]:
    base = ROOT / rel
    out = []
    for p in sorted(base.rglob("*")):
        if p.is_file() and p.suffix in suffixes:
            out.append(str(p.relative_to(ROOT)))
    return out


app_sources = collect("Sources", (".swift",))
top_sources = collect("TopShelf", (".swift",))
test_sources = collect("Tests", (".swift",))
catalogs = collect("Resources/Catalog", (".json",))

ids = {k: xid(k) for k in [
    "project", "app", "top", "tests",
    "appSources", "topSources", "testSources",
    "appResources", "testResources",
    "appFrameworks", "topFrameworks", "testFrameworks",
    "embed", "appDep", "testDep",
    "appProxy", "topProxy",
    "mainGroup", "srcGroup", "topGroup", "testGroup", "resGroup", "prodGroup",
    "appProduct", "topProduct", "testProduct",
    "projConfigs", "appConfigs", "topConfigs", "testConfigs",
    "projDebug", "projRelease", "appDebug", "appRelease", "topDebug", "topRelease", "testDebug", "testRelease",
    "assets", "assetsBuild",
]}

file_ids = {}
build_ids = {}
for path in app_sources + top_sources + test_sources + catalogs + [
    "Assets.xcassets",
    "Brand Assets.brandassets",
    "Resources/Info.plist",
    "Resources/LandscapeLogicsTV.entitlements",
    "TopShelf/Info.plist",
    "TopShelf/TopShelf.entitlements",
]:
    file_ids[path] = xid("file:" + path)
    build_ids[path] = xid("build:" + path)


def fileref(path: str, last: str | None = None) -> str:
    name = Path(path).name
    extra = f" name = {name};" if last else ""
    return f'\t\t{file_ids[path]} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {last or ftype(path)}; path = {path}; sourceTree = SOURCE_ROOT; }};'


def ftype(path: str) -> str:
    if path.endswith(".swift"):
        return "sourcecode.swift"
    if path.endswith(".json"):
        return "text.json"
    if path.endswith(".plist"):
        return "text.plist.xml"
    if path.endswith(".entitlements"):
        return "text.plist.entitlements"
    if path.endswith(".xcassets") or path.endswith(".brandassets"):
        return "folder.assetcatalog"
    return "text"


lines = []
w = lines.append
w("// !$*UTF8*$!")
w("{")
w("\tarchiveVersion = 1;")
w("\tclasses = {};")
w("\tobjectVersion = 56;")
w("\tobjects = {")

w("\n/* Begin PBXBuildFile section */")
for path in app_sources + top_sources + test_sources:
    w(f"\t\t{build_ids[path]} /* {Path(path).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_ids[path]} /* {Path(path).name} */; }};")
for path in catalogs:
    w(f"\t\t{build_ids[path]} /* {Path(path).name} in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ids[path]} /* {Path(path).name} */; }};")
    w(f"\t\t{xid('testres:'+path)} /* {Path(path).name} in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ids[path]} /* {Path(path).name} */; }};")
w(f"\t\t{ids['assetsBuild']} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ids['Assets.xcassets']} /* Assets.xcassets */; }};")
w(f"\t\t{xid('brandBuild')} /* Brand Assets.brandassets in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ids['Brand Assets.brandassets']} /* Brand Assets.brandassets */; }};")
w(f"\t\t{ids['embed']} /* LandscapeLogicsTVTopShelf.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {ids['topProduct']} /* LandscapeLogicsTVTopShelf.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};")
w("/* End PBXBuildFile section */")

w("\n/* Begin PBXContainerItemProxy section */")
w(f"""\t\t{ids['appProxy']} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {ids['project']} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {ids['top']};
\t\t\tremoteInfo = LandscapeLogicsTVTopShelf;
\t\t}};""")
w(f"""\t\t{ids['topProxy']} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {ids['project']} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {ids['app']};
\t\t\tremoteInfo = LandscapeLogicsTV;
\t\t}};""")
w("/* End PBXContainerItemProxy section */")

w("\n/* Begin PBXCopyFilesBuildPhase section */")
w(f"""\t\t{ids['embed'].replace(ids['embed'], xid('embedPhase'))} /* Embed Foundation Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 13;
\t\t\tfiles = (
\t\t\t\t{ids['embed']} /* LandscapeLogicsTVTopShelf.appex in Embed Foundation Extensions */,
\t\t\t);
\t\t\tname = "Embed Foundation Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
w("/* End PBXCopyFilesBuildPhase section */")

w("\n/* Begin PBXFileReference section */")
w(f"\t\t{ids['appProduct']} /* LandscapeLogicsTV.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = LandscapeLogicsTV.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
w(f"\t\t{ids['topProduct']} /* LandscapeLogicsTVTopShelf.appex */ = {{isa = PBXFileReference; explicitFileType = \"wrapper.app-extension\"; includeInIndex = 0; path = LandscapeLogicsTVTopShelf.appex; sourceTree = BUILT_PRODUCTS_DIR; }};")
w(f"\t\t{ids['testProduct']} /* LandscapeLogicsTVTests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = LandscapeLogicsTVTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};")
for path in app_sources + top_sources + test_sources + catalogs:
    w(fileref(path))
w(fileref("Assets.xcassets", "folder.assetcatalog"))
w(fileref("Brand Assets.brandassets", "folder.assetcatalog"))
w(fileref("Resources/Info.plist"))
w(fileref("Resources/LandscapeLogicsTV.entitlements"))
w(fileref("TopShelf/Info.plist"))
w(fileref("TopShelf/TopShelf.entitlements"))
w("/* End PBXFileReference section */")

w("\n/* Begin PBXFrameworksBuildPhase section */")
for key in ("appFrameworks", "topFrameworks", "testFrameworks"):
    w(f"\t\t{ids[key]} /* Frameworks */ = {{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; }};")
w("/* End PBXFrameworksBuildPhase section */")

def group(gid, name, children):
    w(f"\t\t{gid} /* {name} */ = {{")
    w("\t\t\tisa = PBXGroup;")
    w("\t\t\tchildren = (")
    for c, label in children:
        w(f"\t\t\t\t{c} /* {label} */,")
    w("\t\t\t);")
    w(f"\t\t\tname = {name};")
    w("\t\t\tsourceTree = \"<group>\";")
    w("\t\t};")

w("\n/* Begin PBXGroup section */")
group(ids["mainGroup"], "LandscapeLogicsTV", [
    (ids["srcGroup"], "Sources"),
    (ids["topGroup"], "TopShelf"),
    (ids["testGroup"], "Tests"),
    (ids["resGroup"], "Resources"),
    (ids["prodGroup"], "Products"),
])
group(ids["srcGroup"], "Sources", [(file_ids[p], Path(p).name) for p in app_sources])
group(ids["topGroup"], "TopShelf", [(file_ids[p], Path(p).name) for p in top_sources] + [(file_ids["TopShelf/Info.plist"], "Info.plist"), (file_ids["TopShelf/TopShelf.entitlements"], "TopShelf.entitlements")])
group(ids["testGroup"], "Tests", [(file_ids[p], Path(p).name) for p in test_sources])
group(ids["resGroup"], "Resources", [(file_ids["Assets.xcassets"], "Assets.xcassets"), (file_ids["Brand Assets.brandassets"], "Brand Assets.brandassets"), (file_ids["Resources/Info.plist"], "Info.plist"), (file_ids["Resources/LandscapeLogicsTV.entitlements"], "LandscapeLogicsTV.entitlements")] + [(file_ids[p], Path(p).name) for p in catalogs])
group(ids["prodGroup"], "Products", [(ids["appProduct"], "LandscapeLogicsTV.app"), (ids["topProduct"], "LandscapeLogicsTVTopShelf.appex"), (ids["testProduct"], "LandscapeLogicsTVTests.xctest")])
w(f"""\t\t{xid('rootGroup')} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{ids['mainGroup']} /* LandscapeLogicsTV */,
\t\t\t);
\t\t\tsourceTree = \"<group>\";
\t\t}};""")
w("/* End PBXGroup section */")

w("\n/* Begin PBXNativeTarget section */")
w(f"""\t\t{ids['app']} /* LandscapeLogicsTV */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {ids['appConfigs']} /* Build configuration list for PBXNativeTarget "LandscapeLogicsTV" */;
\t\t\tbuildPhases = (
\t\t\t\t{ids['appSources']} /* Sources */,
\t\t\t\t{ids['appFrameworks']} /* Frameworks */,
\t\t\t\t{ids['appResources']} /* Resources */,
\t\t\t\t{xid('embedPhase')} /* Embed Foundation Extensions */,
\t\t\t);
\t\t\tbuildRules = ();
\t\t\tdependencies = (
\t\t\t\t{ids['appDep']} /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = LandscapeLogicsTV;
\t\t\tproductName = LandscapeLogicsTV;
\t\t\tproductReference = {ids['appProduct']} /* LandscapeLogicsTV.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};""")
w(f"""\t\t{ids['top']} /* LandscapeLogicsTVTopShelf */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {ids['topConfigs']} /* Build configuration list for PBXNativeTarget "LandscapeLogicsTVTopShelf" */;
\t\t\tbuildPhases = (
\t\t\t\t{ids['topSources']} /* Sources */,
\t\t\t\t{ids['topFrameworks']} /* Frameworks */,
\t\t\t);
\t\t\tbuildRules = ();
\t\t\tdependencies = ();
\t\t\tname = LandscapeLogicsTVTopShelf;
\t\t\tproductName = LandscapeLogicsTVTopShelf;
\t\t\tproductReference = {ids['topProduct']} /* LandscapeLogicsTVTopShelf.appex */;
\t\t\tproductType = "com.apple.product-type.tv-app-extension";
\t\t}};""")
w(f"""\t\t{ids['tests']} /* LandscapeLogicsTVTests */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {ids['testConfigs']} /* Build configuration list for PBXNativeTarget "LandscapeLogicsTVTests" */;
\t\t\tbuildPhases = (
\t\t\t\t{ids['testSources']} /* Sources */,
\t\t\t\t{ids['testFrameworks']} /* Frameworks */,
\t\t\t\t{ids['testResources']} /* Resources */,
\t\t\t);
\t\t\tbuildRules = ();
\t\t\tdependencies = (
\t\t\t\t{ids['testDep']} /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = LandscapeLogicsTVTests;
\t\t\tproductName = LandscapeLogicsTVTests;
\t\t\tproductReference = {ids['testProduct']} /* LandscapeLogicsTVTests.xctest */;
\t\t\tproductType = "com.apple.product-type.bundle.unit-test";
\t\t}};""")
w("/* End PBXNativeTarget section */")

w("\n/* Begin PBXProject section */")
w(f"""\t\t{ids['project']} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{ids['app']} = {{ CreatedOnToolsVersion = 16.0; }};
\t\t\t\t\t{ids['tests']} = {{ CreatedOnToolsVersion = 16.0; TestTargetID = {ids['app']}; }};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {ids['projConfigs']} /* Build configuration list for PBXProject "LandscapeLogicsTV" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (en, Base);
\t\t\tmainGroup = {xid('rootGroup')};
\t\t\tproductRefGroup = {ids['prodGroup']} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{ids['app']} /* LandscapeLogicsTV */,
\t\t\t\t{ids['top']} /* LandscapeLogicsTVTopShelf */,
\t\t\t\t{ids['tests']} /* LandscapeLogicsTVTests */,
\t\t\t);
\t\t}};""")
w("/* End PBXProject section */")

w("\n/* Begin PBXResourcesBuildPhase section */")
w(f"\t\t{ids['appResources']} /* Resources */ = {{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({ids['assetsBuild']} /* Assets.xcassets in Resources */, {xid('brandBuild')} /* Brand Assets.brandassets in Resources */, " + ", ".join(f"{build_ids[p]} /* {Path(p).name} in Resources */" for p in catalogs) + "); runOnlyForDeploymentPostprocessing = 0; };")
w(f"\t\t{ids['testResources']} /* Resources */ = {{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (" + ", ".join(f"{xid('testres:'+p)} /* {Path(p).name} in Resources */" for p in catalogs) + "); runOnlyForDeploymentPostprocessing = 0; };")
w("/* End PBXResourcesBuildPhase section */")

w("\n/* Begin PBXSourcesBuildPhase section */")
w(f"\t\t{ids['appSources']} /* Sources */ = {{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (" + ", ".join(f"{build_ids[p]} /* {Path(p).name} in Sources */" for p in app_sources) + "); runOnlyForDeploymentPostprocessing = 0; };")
w(f"\t\t{ids['topSources']} /* Sources */ = {{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (" + ", ".join(f"{build_ids[p]} /* {Path(p).name} in Sources */" for p in top_sources) + "); runOnlyForDeploymentPostprocessing = 0; };")
w(f"\t\t{ids['testSources']} /* Sources */ = {{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (" + ", ".join(f"{build_ids[p]} /* {Path(p).name} in Sources */" for p in test_sources) + "); runOnlyForDeploymentPostprocessing = 0; };")
w("/* End PBXSourcesBuildPhase section */")

w("\n/* Begin PBXTargetDependency section */")
w(f"\t\t{ids['appDep']} /* PBXTargetDependency */ = {{isa = PBXTargetDependency; target = {ids['top']} /* LandscapeLogicsTVTopShelf */; targetProxy = {ids['appProxy']} /* PBXContainerItemProxy */; }};")
w(f"\t\t{ids['testDep']} /* PBXTargetDependency */ = {{isa = PBXTargetDependency; target = {ids['app']} /* LandscapeLogicsTV */; targetProxy = {ids['topProxy']} /* PBXContainerItemProxy */; }};")
w("/* End PBXTargetDependency section */")

common = """
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tGCC_NO_COMMON_BLOCKS = YES;
\t\t\t\tSDKROOT = appletvos;
\t\t\t\tTVOS_DEPLOYMENT_TARGET = 18.0;
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = 3;
\t\t\t\tDEVELOPMENT_TEAM = G7Z6VGL633;
"""

w("\n/* Begin XCBuildConfiguration section */")
w(f"""\t\t{ids['projDebug']} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{{common}
\t\t\t\tENABLE_TESTABILITY = YES;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
\t\t\t\tSWIFT_STRICT_CONCURRENCY = complete;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};""")
w(f"""\t\t{ids['projRelease']} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{{common}
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tSWIFT_STRICT_CONCURRENCY = complete;
\t\t\t}};
\t\t\tname = Release;
\t\t}};""")

app_settings = """
\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = "App Icon";
\t\t\t\tCODE_SIGN_ENTITLEMENTS = Resources/LandscapeLogicsTV.entitlements;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = Resources/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";
\t\t\t\tMARKETING_VERSION = 1.0.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.brettcarrick.landscapelogics.tv.grok;
\t\t\t\tPRODUCT_NAME = LandscapeLogicsTV;
\t\t\t\tLL_TV_OAUTH_CLIENT_ID = "";
\t\t\t\tLL_TV_OAUTH_CLIENT_SECRET = "";
"""
for key, name in (("appDebug", "Debug"), ("appRelease", "Release")):
    w(f"""\t\t{ids[key]} /* {name} */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{{app_settings}\t\t\t}};
\t\t\tname = {name};
\t\t}};""")

top_settings = """
\t\t\t\tCODE_SIGN_ENTITLEMENTS = TopShelf/TopShelf.entitlements;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = TopShelf/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks";
\t\t\t\tMARKETING_VERSION = 1.0.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.brettcarrick.landscapelogics.tv.grok.topshelf;
\t\t\t\tPRODUCT_NAME = LandscapeLogicsTVTopShelf;
\t\t\t\tSKIP_INSTALL = YES;
"""
for key, name in (("topDebug", "Debug"), ("topRelease", "Release")):
    w(f"""\t\t{ids[key]} /* {name} */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{{top_settings}\t\t\t}};
\t\t\tname = {name};
\t\t}};""")

test_settings = """
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = YES;
\t\t\t\tMARKETING_VERSION = 1.0.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.brettcarrick.landscapelogics.tv.grok.tests;
\t\t\t\tPRODUCT_NAME = LandscapeLogicsTVTests;
\t\t\t\tTEST_HOST = "$(BUILT_PRODUCTS_DIR)/LandscapeLogicsTV.app/LandscapeLogicsTV";
\t\t\t\tBUNDLE_LOADER = "$(TEST_HOST)";
"""
for key, name in (("testDebug", "Debug"), ("testRelease", "Release")):
    w(f"""\t\t{ids[key]} /* {name} */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{{test_settings}\t\t\t}};
\t\t\tname = {name};
\t\t}};""")
w("/* End XCBuildConfiguration section */")

def cfg_list(lid, debug, release, label):
    w(f"""\t\t{lid} /* Build configuration list for {label} */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{debug} /* Debug */,
\t\t\t\t{release} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};""")

w("\n/* Begin XCConfigurationList section */")
cfg_list(ids["projConfigs"], ids["projDebug"], ids["projRelease"], 'PBXProject "LandscapeLogicsTV"')
cfg_list(ids["appConfigs"], ids["appDebug"], ids["appRelease"], 'PBXNativeTarget "LandscapeLogicsTV"')
cfg_list(ids["topConfigs"], ids["topDebug"], ids["topRelease"], 'PBXNativeTarget "LandscapeLogicsTVTopShelf"')
cfg_list(ids["testConfigs"], ids["testDebug"], ids["testRelease"], 'PBXNativeTarget "LandscapeLogicsTVTests"')
w("/* End XCConfigurationList section */")

w("\t};")
w(f"\trootObject = {ids['project']} /* Project object */;")
w("}")

PROJ.mkdir(parents=True, exist_ok=True)
(PROJ / "project.pbxproj").write_text("\n".join(lines) + "\n")

scheme_dir = PROJ / "xcshareddata" / "xcschemes"
scheme_dir.mkdir(parents=True, exist_ok=True)
(scheme_dir / "LandscapeLogicsTV.xcscheme").write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{ids['app']}" BuildableName = "LandscapeLogicsTV.app" BlueprintName = "LandscapeLogicsTV" ReferencedContainer = "container:LandscapeLogicsTV.xcodeproj"/>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference skipped = "NO">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{ids['tests']}" BuildableName = "LandscapeLogicsTVTests.xctest" BlueprintName = "LandscapeLogicsTVTests" ReferencedContainer = "container:LandscapeLogicsTV.xcodeproj"/>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{ids['app']}" BuildableName = "LandscapeLogicsTV.app" BlueprintName = "LandscapeLogicsTV" ReferencedContainer = "container:LandscapeLogicsTV.xcodeproj"/>
   </LaunchAction>
</Scheme>
""")
print("Wrote", PROJ)
print("App sources", len(app_sources), "tests", len(test_sources))
