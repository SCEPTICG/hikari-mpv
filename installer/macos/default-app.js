// Makes an mpv.app the default app of video files, for "Open videos with
// hikari" in the macOS installer. installer/macos/install.sh runs it:
//
//   osascript -l JavaScript default-app.js <path of mpv.app> <extension>...
//   osascript -l JavaScript default-app.js --check <path of mpv.app> <extension>...
//
// For each extension it takes the type macOS gives files with that name
// (UTTypeCreatePreferredIdentifierForTag), only when that type is a video (it
// conforms to public.audiovisual-content, UTTypeConformsTo: .ts is also
// TypeScript on a Mac with developer tools, and that one is left alone), and
// asks Launch Services to open that type with this mpv.app, by its bundle
// identifier (LSSetDefaultRoleHandlerForContentType, all roles). Prints one
// line per type; exits with an error when any type failed. --check changes
// nothing: it prints, for each extension, its type and whether it is a video,
// then the types it would set.
//
// What JavaScript for Automation can reach: ObjC.import only loads frameworks
// with a BridgeSupport file. Foundation, AppKit and CoreServices have one
// (CoreServices brings the C functions and constants of Launch Services and
// of the UTType* C functions). The UTType class of UniformTypeIdentifiers does
// not reach it, not even with the framework loaded (on macOS 15, "UTType not
// found"), so the C functions are used: deprecated since macOS 12, still
// there. No block is handed to Objective-C (NSWorkspace's
// setDefaultApplicationAtURL:... wants one, which JavaScript for Automation
// cannot be relied on to make), so it is the Launch Services call, as duti and
// other tools use on current macOS.
ObjC.import('Foundation');
ObjC.import('AppKit');
ObjC.import('CoreServices');

for (const name of ['UTTypeCreatePreferredIdentifierForTag', 'UTTypeConformsTo', 'LSSetDefaultRoleHandlerForContentType']) {
    if (typeof $[name] !== 'function') throw new Error(name + ' is not available');
}

// The type of files with that extension, and whether it is a video. The type
// comes back as a bare CFStringRef: castRefToObject makes it an NSString.
function typeOf(ext) {
    const ref = $.UTTypeCreatePreferredIdentifierForTag($.kUTTagClassFilenameExtension, $(ext), null);
    const id = ref ? ObjC.unwrap(ObjC.castRefToObject(ref)) : null;
    if (typeof id !== 'string' || id === '') return { id: null, video: false };
    // A type macOS makes up for an extension no app declares (dyn.*) is no
    // video: such an extension is skipped.
    const video = !id.startsWith('dyn.') && Boolean($.UTTypeConformsTo(ref, $('public.audiovisual-content')));
    return { id: id, video: video };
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
    const ids = [];
    const seen = {};
    for (const ext of argv.slice(1)) {
        const type = typeOf(ext);
        if (check) console.log(ext + ': ' + (type.id || 'no type') + (type.video ? ', video' : ', not a video'));
        if (!type.video) {
            if (!check) console.log(ext + ': no video type, skipped');
            continue;
        }
        if (!seen[type.id]) {
            seen[type.id] = true;
            ids.push(type.id);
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
