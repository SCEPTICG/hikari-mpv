// Makes an mpv.app the default app of video files, for "Open videos with
// hikari" in the macOS installer. installer/macos/install.sh runs it:
//
//   osascript -l JavaScript default-app.js <path of mpv.app> <extension>...
//   osascript -l JavaScript default-app.js --check <path of mpv.app> <extension>...
//
// For each extension it takes the type macOS gives files with that name
// (UTType), only when that type is a video (it conforms to
// public.audiovisual-content: .ts is also TypeScript on a Mac with developer
// tools, and that one is left alone), and asks Launch Services to open that
// type with this mpv.app, by its bundle identifier
// (LSSetDefaultRoleHandlerForContentType, all roles). Prints one line per
// type; exits with an error when any type failed. --check changes nothing: it
// only prints the types it would set, after checking that every call it needs
// is there.
//
// What JavaScript for Automation can reach: ObjC.import only loads frameworks
// with a BridgeSupport file. Foundation, AppKit and CoreServices have one
// (CoreServices brings the C functions and constants of Launch Services).
// UniformTypeIdentifiers, where UTType lives, has none, and importing it fails
// with "nothing found to import". Its classes need no BridgeSupport, only the
// framework loaded in the process: NSBundle loads it, and $.UTType is then
// found by name in the Objective-C runtime like any other class. No block is
// handed to Objective-C (NSWorkspace's setDefaultApplicationAtURL:... wants
// one, which JavaScript for Automation cannot be relied on to make), so it is
// the Launch Services call, as duti and other tools use on current macOS.
ObjC.import('Foundation');
ObjC.import('AppKit');
ObjC.import('CoreServices');

// The UTType class, loading its framework when nothing has loaded it yet.
function utType() {
    if (typeof $.UTType === 'undefined') {
        const fw = $.NSBundle.bundleWithPath('/System/Library/Frameworks/UniformTypeIdentifiers.framework');
        if (fw.isNil() || !fw.load) throw new Error('cannot load UniformTypeIdentifiers.framework');
    }
    if (typeof $.UTType === 'undefined') throw new Error('UTType not found');
    return $.UTType;
}

function run(argv) {
    const check = argv[0] === '--check';
    if (check) argv = argv.slice(1);
    if (argv.length < 2) throw new Error('usage: default-app.js [--check] <mpv.app> <extension>...');
    const appPath = argv[0];
    const app = $.NSURL.fileURLWithPathIsDirectory(appPath, true);
    const bundle = $.NSBundle.bundleWithURL(app);
    if (bundle.isNil() || bundle.bundleIdentifier.isNil()) throw new Error('not an app: ' + appPath);
    const bundleId = ObjC.unwrap(bundle.bundleIdentifier);
    if (typeof $.LSSetDefaultRoleHandlerForContentType !== 'function') {
        throw new Error('LSSetDefaultRoleHandlerForContentType is not available');
    }

    const UTType = utType();
    const video = UTType.typeWithIdentifier('public.audiovisual-content');
    if (video.isNil()) throw new Error('no public.audiovisual-content type');
    const ids = [];
    const seen = {};
    for (const ext of argv.slice(1)) {
        const type = UTType.typeWithFilenameExtension(ext);
        // A type macOS makes up for an unknown extension (dyn.*) is no video.
        if (type.isNil() || !type.conformsToType(video)) {
            console.log(ext + ': no video type, skipped');
            continue;
        }
        const id = ObjC.unwrap(type.identifier);
        if (!seen[id]) {
            seen[id] = true;
            ids.push(id);
        }
    }
    if (ids.length === 0) throw new Error('no video type found');
    if (check) {
        for (const id of ids) console.log(id + ': would open with ' + bundleId);
        return ids.length + ' types found, nothing changed (--check)';
    }

    // A copy just made may not be known to Launch Services yet.
    if (typeof $.LSRegisterURL === 'function') $.LSRegisterURL(app, true);
    let failed = 0;
    for (const id of ids) {
        const status = $.LSSetDefaultRoleHandlerForContentType($(id), $.kLSRolesAll, $(bundleId));
        console.log(id + ': ' + (status === 0 ? 'ok' : 'error ' + status));
        if (status !== 0) failed++;
    }
    if (failed > 0) throw new Error(failed + ' of ' + ids.length + ' types not set');
    return ids.length + ' types open with ' + appPath;
}
