from pathlib import Path

# Temp-branch-only compatibility layer based on Duy Tran's current LiveContainer
# multitask boundary plus StikDebug's current URL contract. Normal single-app
# launch/signing is intentionally left untouched.

# ---------------------------------------------------------------------------
# 1) Run Parallel: use LiveContainer's security-scoped bookmark handoff for
# private guests instead of cloning the executable into the app group.
# ---------------------------------------------------------------------------
p = Path("MultitaskSupport/AppSceneViewController.m")
s = p.read_text()

# This file also has document-directory lookups in its staging helpers. Scope all
# replacement anchors to the guest initializer; searching from byte zero used to
# eat the tail of LCStageAppToAppGroup and leave the Objective-C implementation
# syntactically broken during CI.
init_marker = '''- (instancetype)initWithBundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID delegate:(id<AppSceneViewControllerDelegate>)delegate {\n'''
init_start = s.index(init_marker)
resource_start_marker = '''    NSURL *docURL = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;\n'''
resource_end_marker = '''    item.userInfo = userInfo;\n'''
start = s.index(resource_start_marker, init_start)
end = s.index(resource_end_marker, start)

resource_block = r'''    NSURL *docURL = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"LCSharePrivateDataWithLiveProcess"]) {
        NSData *bookmarkData = [docURL bookmarkDataWithOptions:(1<<11)
                                   includingResourceValuesForKeys:0
                                                    relativeToURL:0
                                                            error:0];
        if (bookmarkData) {
            [bookmarks addObject:bookmarkData];
        }
    } else {
        // Match current upstream LiveContainer: private multitask guests stay at
        // their original signed path. LiveProcess receives narrowly-scoped
        // sandbox extensions for the bundle, selected data container and tweaks.
        bool isSharedApp = false;
        NSBundle *bundle = [LCSharedUtils findBundleWithBundleId:bundleId
                                                  isSharedAppOut:&isSharedApp];
        if (!isSharedApp) {
            NSURL *dataURL = [docURL URLByAppendingPathComponent:
                [NSString stringWithFormat:@"Data/Application/%@", dataUUID]];
            NSURL *tweaksURL = [docURL URLByAppendingPathComponent:@"Tweaks"];

            NSData *bundleBookmark = [bundle.bundleURL bookmarkDataWithOptions:(1<<11)
                                                    includingResourceValuesForKeys:0
                                                                     relativeToURL:0
                                                                             error:0];
            NSData *containerBookmark = [dataURL bookmarkDataWithOptions:(1<<11)
                                               includingResourceValuesForKeys:0
                                                                relativeToURL:0
                                                                        error:0];
            NSData *tweaksBookmark = [tweaksURL bookmarkDataWithOptions:(1<<11)
                                              includingResourceValuesForKeys:0
                                                               relativeToURL:0
                                                                       error:0];
            if (bundleBookmark) [bookmarks addObject:bundleBookmark];
            if (containerBookmark) [bookmarks addObject:containerBookmark];
            if (tweaksBookmark) [bookmarks addObject:tweaksBookmark];

            if (!bundleBookmark || !containerBookmark || !tweaksBookmark) {
                NSLog(@"[FlekDeck] LiveProcess bookmark creation incomplete: bundle=%d container=%d tweaks=%d",
                      bundleBookmark != nil, containerBookmark != nil, tweaksBookmark != nil);
            }
        }
    }
'''
s = s[:start] + resource_block + s[end:]

stage_marker = '''    // Local app files are staged into the app group so the extension can reach\n'''
stage_start = s.index(stage_marker, init_start)
return_marker = '''    return self;\n}\n'''
stage_end = s.index(return_marker, stage_start)
launch_block = r'''    // Follow upstream LiveContainer's multitask launch boundary. The security
    // scopes above are resolved by LiveProcess before LiveContainerMain enters
    // the guest. Do not move/copy the signed executable to a second path.
    [self beginExtensionRequestWithItem:item delegate:delegate];

'''
s = s[:stage_start] + launch_block + s[stage_end:]
p.write_text(s)

# ---------------------------------------------------------------------------
# 2) Current StikDebug contract for host JIT acquisition.
# StikDebug now targets the exact process PID via stikdebug://enable-jit.
# Keep the legacy internal-LC discovery path compatible with older installs.
# ---------------------------------------------------------------------------
p = Path("LiveContainerSwiftUI/Utilities/LCUtilsExtensions.swift")
s = p.read_text()
host_marker = '''        } else if jitEnabler == .StikJIT || jitEnabler == .StikJITLC {
'''
side_store_marker = '''        } else if jitEnabler == .SideStore {
'''
new_stik_branch = r'''        } else if jitEnabler == .StikJIT || jitEnabler == .StikJITLC {
            guard let bundleID = Bundle.main.bundleIdentifier else {
                onServerMessage?("Unable to determine FlekDeck's bundle identifier for StikDebug.")
                return false
            }

            var request = URLComponents()
            request.scheme = "stikdebug"
            request.host = "enable-jit"
            request.queryItems = [
                URLQueryItem(name: "bundle-id", value: bundleID),
                URLQueryItem(name: "pid", value: String(ProcessInfo.processInfo.processIdentifier))
            ]
            if let script, !script.isEmpty {
                request.queryItems?.append(URLQueryItem(name: "script-data", value: script))
            }
            guard let directURL = request.url else {
                onServerMessage?("Unable to build the StikDebug JIT request.")
                return false
            }

            if jitEnabler == .StikJITLC {
                let encodedURL = Data(directURL.absoluteString.utf8).base64EncodedString()

                var appToLaunch: LCAppModel?
                // Find an app that can respond to the current StikDebug scheme.
                appLoop:
                for app in DataManager.shared.model.apps {
                    if let schemes = app.appInfo.urlSchemes(),
                       (schemes.contains("stikdebug") || schemes.contains("stikjit")) {
                        appToLaunch = app
                        break appLoop
                    }
                }
                guard let appToLaunch else {
                    onServerMessage?("StikDebug is not installed in LiveContainer.")
                    return false
                }

                if !appToLaunch.uiIsShared {
                    onServerMessage?("StikDebug is installed in LiveContainer, but is not a shared app. Convert it to a shared app to continue.")
                    return false
                }
                var freeScheme = LCSharedUtils.getContainerUsingLCScheme(withFolderName: appToLaunch.uiDefaultDataFolder)
                if freeScheme == nil {
                    forEachInstalledLC(isFree: true) { scheme, shouldBreak in
                        freeScheme = scheme
                        shouldBreak = true
                    }
                }
                guard let freeScheme else {
                    onServerMessage?("No free LiveContainer is available. Please either: \\n(1)close one, \\n(2)install a new one, \\n(3)choose another method to enable JIT.")
                    return false
                }

                var extensionURL = URLComponents()
                extensionURL.scheme = freeScheme
                extensionURL.host = "open-url"
                extensionURL.queryItems = [URLQueryItem(name: "url", value: encodedURL)]
                guard let launchURL = extensionURL.url else {
                    onServerMessage?("Unable to build the LiveContainer StikDebug handoff.")
                    return false
                }
                LCUtils.appGroupUserDefault.set(freeScheme, forKey: "LCLaunchExtensionScheme")
                LCUtils.appGroupUserDefault.set(appToLaunch.appInfo.relativeBundlePath, forKey: "LCLaunchExtensionBundleID")
                LCUtils.appGroupUserDefault.set(Date.now, forKey: "LCLaunchExtensionLaunchDate")
                onServerMessage?("JIT acquisition will continue in another LiveContainer.")
                let opened = await UIApplication.shared.open(launchURL)
                if !opened {
                    onServerMessage?("Unable to open the LiveContainer StikDebug handoff.")
                }
            } else {
                onServerMessage?("JIT acquisition will continue in StikDebug.")
                let opened = await UIApplication.shared.open(directURL)
                if !opened {
                    onServerMessage?("Unable to open StikDebug. Install or update StikDebug, then try again.")
                }
            }
        }
'''
if host_marker in s:
    host_start = s.index(host_marker)
    host_end = s.index(side_store_marker, host_start + len(host_marker))
    s = s[:host_start] + new_stik_branch + s[host_end:]
elif 'request.scheme = "stikdebug"' not in s:
    raise SystemExit("LCUtilsExtensions StikDebug host URL anchor not found")
p.write_text(s)

# ---------------------------------------------------------------------------
# 3) Current StikDebug contract for multitask/LiveProcess PID attachment.
# ---------------------------------------------------------------------------
p = Path("LiveContainerSwiftUI/Views/AppList/LCAppListView.swift")
s = p.read_text()
pid_marker = '''                if let url = URL(string: "stikjit://enable-jit?bundle-id=
'''
new_pid_marker = '''                if let url = URL(string: "stikdebug://enable-jit?bundle-id=
'''
if pid_marker in s:
    s = s.replace(pid_marker, new_pid_marker, 1)
elif 'request.scheme = "stikdebug"' not in s:
    raise SystemExit("LCAppListView StikDebug PID URL anchor not found")
s = s.replace('''                            return app.appInfo.urlSchemes().contains("stikjit") &&
''',
              '''                            return (app.appInfo.urlSchemes().contains("stikdebug") || app.appInfo.urlSchemes().contains("stikjit")) &&
''')
p.write_text(s)

# ---------------------------------------------------------------------------
# 4) Legacy relaunch helper: prefer the current external StikDebug scheme while
# retaining the old scheme as a fallback for older StikDebug builds.
# ---------------------------------------------------------------------------
p = Path("LiveContainer/LCSharedUtils.m")
s = p.read_text()
old_legacy = '''        } else if ([application canOpenURL:[NSURL URLWithString:@"stikjit://"]]) {\n            urlScheme = @"stikjit://enable-jit?bundle-id=%@";\n        } else if ([application canOpenURL:[NSURL URLWithString:@"sidestore://"]]) {\n'''
new_legacy = '''        } else if ([application canOpenURL:[NSURL URLWithString:@"stikdebug://"]]) {\n            urlScheme = @"stikdebug://enable-jit?bundle-id=%@";\n        } else if ([application canOpenURL:[NSURL URLWithString:@"stikjit://"]]) {\n            urlScheme = @"stikjit://enable-jit?bundle-id=%@";\n        } else if ([application canOpenURL:[NSURL URLWithString:@"sidestore://"]]) {\n'''
if old_legacy in s:
    s = s.replace(old_legacy, new_legacy, 1)
p.write_text(s)

print("Aligned FlekDeck Parallel launch with LiveContainer bookmarks and current StikDebug PID routing.")