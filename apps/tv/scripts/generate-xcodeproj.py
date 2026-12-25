#!/usr/bin/env python3
"""Generates a clean, deterministic Xcode project for LandscapeLogicsTV (tvOS 18+, Swift 6)
including the Top Shelf extension and local LLTVCore Swift package.
Zero manual Xcode GUI steps required."""

import hashlib
import os
from pathlib import Path

TV_ROOT = Path(__file__).resolve().parent.parent
PROJ_DIR = TV_ROOT / "LandscapeLogicsTV.xcodeproj"
SCHEME_DIR = PROJ_DIR / "xcshareddata" / "xcschemes"
PROJ_DIR.mkdir(parents=True, exist_ok=True)
SCHEME_DIR.mkdir(parents=True, exist_ok=True)


def oid(seed: str) -> str:
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


app_swift_files = sorted(
    str(p.relative_to(TV_ROOT))
    for p in (TV_ROOT / "LandscapeLogicsTV" / "Sources").rglob("*.swift")
)
topshelf_swift_files = sorted(
    str(p.relative_to(TV_ROOT))
    for p in (TV_ROOT / "LandscapeLogicsTVTopShelf").rglob("*.swift")
)

# Stable IDs
ID_PROJECT = oid("project")
ID_MAIN_GROUP = oid("group:main")
ID_APP_GROUP = oid("group:app")
ID_TOPSHELF_GROUP = oid("group:topshelf")
ID_PRODUCTS_GROUP = oid("group:products")
ID_FRAMEWORKS_GROUP = oid("group:frameworks")

ID_APP_PRODUCT = oid("product:app")
ID_TOPSHELF_PRODUCT = oid("product:topshelf")

ID_APP_TARGET = oid("target:app")
ID_TOPSHELF_TARGET = oid("target:topshelf")

ID_APP_SOURCES_PHASE = oid("phase:app:sources")
ID_APP_FRAMEWORKS_PHASE = oid("phase:app:frameworks")
ID_APP_RESOURCES_PHASE = oid("phase:app:resources")
ID_APP_CATALOG_SCRIPT_PHASE = oid("phase:app:catalog_script")
ID_APP_EMBED_EXT_PHASE = oid("phase:app:embed_ext")

ID_TOPSHELF_SOURCES_PHASE = oid("phase:topshelf:sources")
ID_TOPSHELF_FRAMEWORKS_PHASE = oid("phase:topshelf:frameworks")
ID_TOPSHELF_RESOURCES_PHASE = oid("phase:topshelf:resources")

ID_TARGET_DEP = oid("dep:app->topshelf")
ID_CONTAINER_PROXY = oid("proxy:topshelf")
ID_EMBED_EXT_BUILDFILE = oid("bf:embed_topshelf")

ID_ASSETS_REF = oid("ref:assets")
ID_ASSETS_BF = oid("bf:assets")
ID_APP_PLIST_REF = oid("ref:app:plist")
ID_APP_ENT_REF = oid("ref:app:entitlements")
ID_TOPSHELF_PLIST_REF = oid("ref:topshelf:plist")
ID_TOPSHELF_ENT_REF = oid("ref:topshelf:entitlements")

ID_LOCAL_PKG_REF = oid("pkg:LLTVCore")
ID_PKG_PROD_APP = oid("pkgprod:app:LLTVCore")
ID_PKG_PROD_TOPSHELF = oid("pkgprod:topshelf:LLTVCore")
ID_PKG_BF_APP = oid("bf:app:LLTVCore")
ID_PKG_BF_TOPSHELF = oid("bf:topshelf:LLTVCore")

ID_TVSERVICES_REF = oid("ref:TVServices.framework")
ID_TVSERVICES_BF = oid("bf:topshelf:TVServices")

ID_PROJ_CFG_LIST = oid("cfglist:project")
ID_PROJ_DBG = oid("cfg:project:debug")
ID_PROJ_REL = oid("cfg:project:release")

ID_APP_CFG_LIST = oid("cfglist:app")
ID_APP_DBG = oid("cfg:app:debug")
ID_APP_REL = oid("cfg:app:release")

ID_TOPSHELF_CFG_LIST = oid("cfglist:topshelf")
ID_TOPSHELF_DBG = oid("cfg:topshelf:debug")
ID_TOPSHELF_REL = oid("cfg:topshelf:release")

build_files = []
file_refs = []
app_source_bfs = []
topshelf_source_bfs = []
app_group_children = []
topshelf_group_children = []

for rel in app_swift_files:
    ref_id = oid(f"ref:{rel}")
    bf_id = oid(f"bf:{rel}")
    name = os.path.basename(rel)
    file_refs.append(f'\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = "{name}"; path = "{rel}"; sourceTree = "<group>"; }};')
    build_files.append(f'\t\t{bf_id} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref_id} /* {name} */; }};')
    app_source_bfs.append(f'\t\t\t\t{bf_id} /* {name} in Sources */,')
    app_group_children.append(f'\t\t\t\t{ref_id} /* {name} */,')

for rel in topshelf_swift_files:
    ref_id = oid(f"ref:{rel}")
    bf_id = oid(f"bf:{rel}")
    name = os.path.basename(rel)
    file_refs.append(f'\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = "{name}"; path = "{rel}"; sourceTree = "<group>"; }};')
    build_files.append(f'\t\t{bf_id} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref_id} /* {name} */; }};')
    topshelf_source_bfs.append(f'\t\t\t\t{bf_id} /* {name} in Sources */,')
    topshelf_group_children.append(f'\t\t\t\t{ref_id} /* {name} */,')

# Static file references
file_refs.extend([
    f'\t\t{ID_APP_PRODUCT} /* LandscapeLogicsTV.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = LandscapeLogicsTV.app; sourceTree = BUILT_PRODUCTS_DIR; }};',
    f'\t\t{ID_TOPSHELF_PRODUCT} /* LandscapeLogicsTVTopShelf.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = LandscapeLogicsTVTopShelf.appex; sourceTree = BUILT_PRODUCTS_DIR; }};',
    f'\t\t{ID_ASSETS_REF} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; name = Assets.xcassets; path = LandscapeLogicsTV/Assets.xcassets; sourceTree = "<group>"; }};',
    f'\t\t{ID_APP_PLIST_REF} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; name = Info.plist; path = LandscapeLogicsTV/Info.plist; sourceTree = "<group>"; }};',
    f'\t\t{ID_APP_ENT_REF} /* LandscapeLogicsTV.entitlements */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; name = LandscapeLogicsTV.entitlements; path = LandscapeLogicsTV/LandscapeLogicsTV.entitlements; sourceTree = "<group>"; }};',
    f'\t\t{ID_TOPSHELF_PLIST_REF} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; name = Info.plist; path = LandscapeLogicsTVTopShelf/Info.plist; sourceTree = "<group>"; }};',
    f'\t\t{ID_TOPSHELF_ENT_REF} /* LandscapeLogicsTVTopShelf.entitlements */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; name = LandscapeLogicsTVTopShelf.entitlements; path = LandscapeLogicsTVTopShelf/LandscapeLogicsTVTopShelf.entitlements; sourceTree = "<group>"; }};',
    f'\t\t{ID_TVSERVICES_REF} /* TVServices.framework */ = {{isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = TVServices.framework; path = System/Library/Frameworks/TVServices.framework; sourceTree = SDKROOT; }};',
])

build_files.extend([
    f'\t\t{ID_ASSETS_BF} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {ID_ASSETS_REF} /* Assets.xcassets */; }};',
    f'\t\t{ID_PKG_BF_APP} /* LLTVCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {ID_PKG_PROD_APP} /* LLTVCore */; }};',
    f'\t\t{ID_PKG_BF_TOPSHELF} /* LLTVCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {ID_PKG_PROD_TOPSHELF} /* LLTVCore */; }};',
    f'\t\t{ID_TVSERVICES_BF} /* TVServices.framework in Frameworks */ = {{isa = PBXBuildFile; fileRef = {ID_TVSERVICES_REF} /* TVServices.framework */; }};',
    f'\t\t{ID_EMBED_EXT_BUILDFILE} /* LandscapeLogicsTVTopShelf.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {ID_TOPSHELF_PRODUCT} /* LandscapeLogicsTVTopShelf.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};',
])

app_group_children.extend([
    f'\t\t\t\t{ID_ASSETS_REF} /* Assets.xcassets */,',
    f'\t\t\t\t{ID_APP_PLIST_REF} /* Info.plist */,',
    f'\t\t\t\t{ID_APP_ENT_REF} /* LandscapeLogicsTV.entitlements */,',
])

topshelf_group_children.extend([
    f'\t\t\t\t{ID_TOPSHELF_PLIST_REF} /* Info.plist */,',
    f'\t\t\t\t{ID_TOPSHELF_ENT_REF} /* LandscapeLogicsTVTopShelf.entitlements */,',
])

catalog_script = (
    'set -euo pipefail\\n'
    'SRC=\\"${SRCROOT}/../mac/Sources/GroundworkCore/Resources\\"\\n'
    'DST=\\"${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/Catalog\\"\\n'
    'mkdir -p \\"$DST\\"\\n'
    'for f in plants.json items.json materials.json wall-presets.json; do\\n'
    '  if [ -f \\"$SRC/$f\\" ]; then\\n'
    '    cp -f \\"$SRC/$f\\" \\"$DST/$f\\"\\n'
    '  fi\\n'
    'done\\n'
)

pbxproj = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
		{ID_CONTAINER_PROXY} /* PBXContainerItemProxy */ = {{
			isa = PBXContainerItemProxy;
			containerPortal = {ID_PROJECT} /* Project object */;
			proxyType = 1;
			remoteGlobalIDString = {ID_TOPSHELF_TARGET};
			remoteInfo = LandscapeLogicsTVTopShelf;
		}};
/* End PBXContainerItemProxy section */

/* Begin PBXCopyFilesBuildPhase section */
		{ID_APP_EMBED_EXT_PHASE} /* Embed Foundation Extensions */ = {{
			isa = PBXCopyFilesBuildPhase;
			buildActionMask = 2147483647;
			dstPath = "";
			dstSubfolderSpec = 13;
			files = (
				{ID_EMBED_EXT_BUILDFILE} /* LandscapeLogicsTVTopShelf.appex in Embed Foundation Extensions */,
			);
			name = "Embed Foundation Extensions";
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
{chr(10).join(file_refs)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{ID_APP_FRAMEWORKS_PHASE} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{ID_PKG_BF_APP} /* LLTVCore in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ID_TOPSHELF_FRAMEWORKS_PHASE} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{ID_PKG_BF_TOPSHELF} /* LLTVCore in Frameworks */,
				{ID_TVSERVICES_BF} /* TVServices.framework in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{ID_MAIN_GROUP} = {{
			isa = PBXGroup;
			children = (
				{ID_APP_GROUP} /* LandscapeLogicsTV */,
				{ID_TOPSHELF_GROUP} /* LandscapeLogicsTVTopShelf */,
				{ID_FRAMEWORKS_GROUP} /* Frameworks */,
				{ID_PRODUCTS_GROUP} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{ID_APP_GROUP} /* LandscapeLogicsTV */ = {{
			isa = PBXGroup;
			children = (
{chr(10).join(app_group_children)}
			);
			name = LandscapeLogicsTV;
			sourceTree = "<group>";
		}};
		{ID_TOPSHELF_GROUP} /* LandscapeLogicsTVTopShelf */ = {{
			isa = PBXGroup;
			children = (
{chr(10).join(topshelf_group_children)}
			);
			name = LandscapeLogicsTVTopShelf;
			sourceTree = "<group>";
		}};
		{ID_FRAMEWORKS_GROUP} /* Frameworks */ = {{
			isa = PBXGroup;
			children = (
				{ID_TVSERVICES_REF} /* TVServices.framework */,
			);
			name = Frameworks;
			sourceTree = "<group>";
		}};
		{ID_PRODUCTS_GROUP} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{ID_APP_PRODUCT} /* LandscapeLogicsTV.app */,
				{ID_TOPSHELF_PRODUCT} /* LandscapeLogicsTVTopShelf.appex */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{ID_APP_TARGET} /* LandscapeLogicsTV */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {ID_APP_CFG_LIST} /* Build configuration list for PBXNativeTarget "LandscapeLogicsTV" */;
			buildPhases = (
				{ID_APP_SOURCES_PHASE} /* Sources */,
				{ID_APP_FRAMEWORKS_PHASE} /* Frameworks */,
				{ID_APP_RESOURCES_PHASE} /* Resources */,
				{ID_APP_CATALOG_SCRIPT_PHASE} /* Copy Shared Native Catalogs */,
				{ID_APP_EMBED_EXT_PHASE} /* Embed Foundation Extensions */,
			);
			buildRules = (
			);
			dependencies = (
				{ID_TARGET_DEP} /* PBXTargetDependency */,
			);
			name = LandscapeLogicsTV;
			packageProductDependencies = (
				{ID_PKG_PROD_APP} /* LLTVCore */,
			);
			productName = LandscapeLogicsTV;
			productReference = {ID_APP_PRODUCT} /* LandscapeLogicsTV.app */;
			productType = "com.apple.product-type.application";
		}};
		{ID_TOPSHELF_TARGET} /* LandscapeLogicsTVTopShelf */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {ID_TOPSHELF_CFG_LIST} /* Build configuration list for PBXNativeTarget "LandscapeLogicsTVTopShelf" */;
			buildPhases = (
				{ID_TOPSHELF_SOURCES_PHASE} /* Sources */,
				{ID_TOPSHELF_FRAMEWORKS_PHASE} /* Frameworks */,
				{ID_TOPSHELF_RESOURCES_PHASE} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = LandscapeLogicsTVTopShelf;
			packageProductDependencies = (
				{ID_PKG_PROD_TOPSHELF} /* LLTVCore */,
			);
			productName = LandscapeLogicsTVTopShelf;
			productReference = {ID_TOPSHELF_PRODUCT} /* LandscapeLogicsTVTopShelf.appex */;
			productType = "com.apple.product-type.app-extension";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{ID_PROJECT} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1600;
				LastUpgradeCheck = 1600;
				TargetAttributes = {{
					{ID_APP_TARGET} = {{
						CreatedOnToolsVersion = 16.0;
					}};
					{ID_TOPSHELF_TARGET} = {{
						CreatedOnToolsVersion = 16.0;
					}};
				}};
			}};
			buildConfigurationList = {ID_PROJ_CFG_LIST} /* Build configuration list for PBXProject "LandscapeLogicsTV" */;
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
			);
			mainGroup = {ID_MAIN_GROUP};
			packageReferences = (
				{ID_LOCAL_PKG_REF} /* XCLocalSwiftPackageReference "Packages/LLTVCore" */,
			);
			productRefGroup = {ID_PRODUCTS_GROUP} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{ID_APP_TARGET} /* LandscapeLogicsTV */,
				{ID_TOPSHELF_TARGET} /* LandscapeLogicsTVTopShelf */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{ID_APP_RESOURCES_PHASE} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{ID_ASSETS_BF} /* Assets.xcassets in Resources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ID_TOPSHELF_RESOURCES_PHASE} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXShellScriptBuildPhase section */
		{ID_APP_CATALOG_SCRIPT_PHASE} /* Copy Shared Native Catalogs */ = {{
			isa = PBXShellScriptBuildPhase;
			alwaysOutOfDate = 1;
			buildActionMask = 2147483647;
			files = (
			);
			inputFileListPaths = (
			);
			inputPaths = (
			);
			name = "Copy Shared Native Catalogs";
			outputFileListPaths = (
			);
			outputPaths = (
			);
			runOnlyForDeploymentPostprocessing = 0;
			shellPath = /bin/sh;
			shellScript = "{catalog_script}";
		}};
/* End PBXShellScriptBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{ID_APP_SOURCES_PHASE} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(app_source_bfs)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ID_TOPSHELF_SOURCES_PHASE} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(topshelf_source_bfs)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
		{ID_TARGET_DEP} /* PBXTargetDependency */ = {{
			isa = PBXTargetDependency;
			target = {ID_TOPSHELF_TARGET} /* LandscapeLogicsTVTopShelf */;
			targetProxy = {ID_CONTAINER_PROXY} /* PBXContainerItemProxy */;
		}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
		{ID_PROJ_DBG} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 1;
				DEVELOPMENT_TEAM = G7Z6VGL633;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_USER_SCRIPT_SANDBOXING = NO;
				GCC_OPTIMIZATION_LEVEL = 0;
				MARKETING_VERSION = 1.0.0;
				MTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
				ONLY_ACTIVE_ARCH = YES;
				SDKROOT = appletvos;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
				SWIFT_VERSION = 6.0;
				TARGETED_DEVICE_FAMILY = 3;
				TVOS_DEPLOYMENT_TARGET = 18.0;
			}};
			name = Debug;
		}};
		{ID_PROJ_REL} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 1;
				DEVELOPMENT_TEAM = G7Z6VGL633;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_USER_SCRIPT_SANDBOXING = NO;
				MARKETING_VERSION = 1.0.0;
				SDKROOT = appletvos;
				SWIFT_COMPILATION_MODE = wholemodule;
				SWIFT_VERSION = 6.0;
				TARGETED_DEVICE_FAMILY = 3;
				TVOS_DEPLOYMENT_TARGET = 18.0;
			}};
			name = Release;
		}};
		{ID_APP_DBG} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = "App Icon & Top Shelf Image";
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_ENTITLEMENTS = LandscapeLogicsTV/LandscapeLogicsTV.entitlements;
				DEVELOPMENT_TEAM = G7Z6VGL633;
				INFOPLIST_FILE = LandscapeLogicsTV/Info.plist;
				INFOPLIST_KEY_CFBundleDisplayName = "LL TV (Gemini)";
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = com.brettcarrick.landscapelogics.tv.gemini;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SDKROOT = appletvos;
				SUPPORTED_PLATFORMS = "appletvos appletvsimulator";
				SWIFT_VERSION = 6.0;
				TARGETED_DEVICE_FAMILY = 3;
				TVOS_DEPLOYMENT_TARGET = 18.0;
			}};
			name = Debug;
		}};
		{ID_APP_REL} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = "App Icon & Top Shelf Image";
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_ENTITLEMENTS = LandscapeLogicsTV/LandscapeLogicsTV.entitlements;
				DEVELOPMENT_TEAM = G7Z6VGL633;
				INFOPLIST_FILE = LandscapeLogicsTV/Info.plist;
				INFOPLIST_KEY_CFBundleDisplayName = "LL TV (Gemini)";
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = com.brettcarrick.landscapelogics.tv.gemini;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SDKROOT = appletvos;
				SUPPORTED_PLATFORMS = "appletvos appletvsimulator";
				SWIFT_VERSION = 6.0;
				TARGETED_DEVICE_FAMILY = 3;
				TVOS_DEPLOYMENT_TARGET = 18.0;
			}};
			name = Release;
		}};
		{ID_TOPSHELF_DBG} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				APPLICATION_EXTENSION_API_ONLY = YES;
				CODE_SIGN_ENTITLEMENTS = LandscapeLogicsTVTopShelf/LandscapeLogicsTVTopShelf.entitlements;
				DEVELOPMENT_TEAM = G7Z6VGL633;
				INFOPLIST_FILE = LandscapeLogicsTVTopShelf/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
					"@executable_path/../../Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = com.brettcarrick.landscapelogics.tv.gemini.topshelf;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SDKROOT = appletvos;
				SKIP_INSTALL = YES;
				SUPPORTED_PLATFORMS = "appletvos appletvsimulator";
				SWIFT_VERSION = 6.0;
				TARGETED_DEVICE_FAMILY = 3;
				TVOS_DEPLOYMENT_TARGET = 18.0;
			}};
			name = Debug;
		}};
		{ID_TOPSHELF_REL} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				APPLICATION_EXTENSION_API_ONLY = YES;
				CODE_SIGN_ENTITLEMENTS = LandscapeLogicsTVTopShelf/LandscapeLogicsTVTopShelf.entitlements;
				DEVELOPMENT_TEAM = G7Z6VGL633;
				INFOPLIST_FILE = LandscapeLogicsTVTopShelf/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
					"@executable_path/../../Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = com.brettcarrick.landscapelogics.tv.gemini.topshelf;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SDKROOT = appletvos;
				SKIP_INSTALL = YES;
				SUPPORTED_PLATFORMS = "appletvos appletvsimulator";
				SWIFT_VERSION = 6.0;
				TARGETED_DEVICE_FAMILY = 3;
				TVOS_DEPLOYMENT_TARGET = 18.0;
			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{ID_PROJ_CFG_LIST} /* Build configuration list for PBXProject "LandscapeLogicsTV" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{ID_PROJ_DBG} /* Debug */,
				{ID_PROJ_REL} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{ID_APP_CFG_LIST} /* Build configuration list for PBXNativeTarget "LandscapeLogicsTV" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{ID_APP_DBG} /* Debug */,
				{ID_APP_REL} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{ID_TOPSHELF_CFG_LIST} /* Build configuration list for PBXNativeTarget "LandscapeLogicsTVTopShelf" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{ID_TOPSHELF_DBG} /* Debug */,
				{ID_TOPSHELF_REL} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
		{ID_LOCAL_PKG_REF} /* XCLocalSwiftPackageReference "Packages/LLTVCore" */ = {{
			isa = XCLocalSwiftPackageReference;
			relativePath = Packages/LLTVCore;
		}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		{ID_PKG_PROD_APP} /* LLTVCore */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {ID_LOCAL_PKG_REF} /* XCLocalSwiftPackageReference "Packages/LLTVCore" */;
			productName = LLTVCore;
		}};
		{ID_PKG_PROD_TOPSHELF} /* LLTVCore */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {ID_LOCAL_PKG_REF} /* XCLocalSwiftPackageReference "Packages/LLTVCore" */;
			productName = LLTVCore;
		}};
/* End XCSwiftPackageProductDependency section */
	}};
	rootObject = {ID_PROJECT} /* Project object */;
}}
"""

(PROJ_DIR / "project.pbxproj").write_text(pbxproj, encoding="utf-8")

xcscheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{ID_APP_TARGET}"
               BuildableName = "LandscapeLogicsTV.app"
               BlueprintName = "LandscapeLogicsTV"
               ReferencedContainer = "container:LandscapeLogicsTV.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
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
            BlueprintIdentifier = "{ID_APP_TARGET}"
            BuildableName = "LandscapeLogicsTV.app"
            BlueprintName = "LandscapeLogicsTV"
            ReferencedContainer = "container:LandscapeLogicsTV.xcodeproj">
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
            BlueprintIdentifier = "{ID_APP_TARGET}"
            BuildableName = "LandscapeLogicsTV.app"
            BlueprintName = "LandscapeLogicsTV"
            ReferencedContainer = "container:LandscapeLogicsTV.xcodeproj">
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

(SCHEME_DIR / "LandscapeLogicsTV.xcscheme").write_text(xcscheme, encoding="utf-8")
print(f"Generated {PROJ_DIR} with {len(app_swift_files)} app files and {len(topshelf_swift_files)} Top Shelf files.")
