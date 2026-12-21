// Makes an mpv.app the default app of video files, for "Open videos with
// hikari" in the macOS installer. installer/macos/install.sh runs it:
//
//   osascript -l JavaScript default-app.js <path of mpv.app> <extension>...
//
// For each extension it takes the type macOS gives files with that name
// (UTType), only when that type is a video (it conforms to
// public.audiovisual-content: .ts is also TypeScript on a Mac with developer
// tools, and that one is left alone), and asks Launch Services to open that
// type with this mpv.app (NSWorkspace, macOS 12 or later). When macOS asks the
// user to confirm a change, the user's answer stands: a type refused there
// counts as failed and nothing else is tried for it. Only if that call is
// missing does it use the older LSSetDefaultRoleHandlerForContentType, by
// bundle identifier. Prints one line per type; exits with an error when any
// type failed.
ObjC.import('AppKit');
ObjC.import('CoreServices');
ObjC.import('UniformTypeIdentifiers');

function run(argv) {
    if (argv.length < 2) throw new Error('usage: default-app.js <mpv.app> <extension>...');
    const appPath = argv[0];
    const app = $.NSURL.fileURLWithPathIsDirectory(appPath, true);
    const bundle = $.NSBundle.bundleWithURL(app);
    if (bundle.isNil() || bundle.bundleIdentifier.isNil()) throw new Error('not an app: ' + appPath);
    const bundleId = ObjC.unwrap(bundle.bundleIdentifier);
    // A copy just made may not be known to Launch Services yet.
    $.LSRegisterURL(app, true);

    const video = $.UTType.typeWithIdentifier('public.audiovisual-content');
    const types = [];
    const seen = {};
    for (const ext of argv.slice(1)) {
        const type = $.UTType.typeWithFilenameExtension(ext);
        // A type macOS makes up for an unknown extension (dyn.*) is no video.
        if (type.isNil() || !type.conformsToType(video)) {
            console.log(ext + ': no video type, skipped');
            continue;
        }
        const id = ObjC.unwrap(type.identifier);
        if (!seen[id]) {
            seen[id] = true;
            types.push({ id: id, type: type });
        }
    }

    const ws = $.NSWorkspace.sharedWorkspace;
    let failed = 0;
    if (typeof ws.setDefaultApplicationAtURLToOpenContentTypeCompletionHandler === 'function') {
        const state = { pending: types.length, results: {} };
        for (const t of types) {
            ws.setDefaultApplicationAtURLToOpenContentTypeCompletionHandler(app, t.type, function (error) {
                state.results[t.id] = (error && !error.isNil()) ? ObjC.unwrap(error.localizedDescription) : 'ok';
                state.pending--;
            });
        }
        // The answers come through the run loop (and after any question macOS asks).
        const until = Date.now() + 300000;
        while (state.pending > 0 && Date.now() < until) {
            $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.2));
        }
        for (const t of types) {
            const r = state.results[t.id] || 'no answer';
            console.log(t.id + ': ' + r);
            if (r !== 'ok') failed++;
        }
    } else {
        for (const t of types) {
            const status = $.LSSetDefaultRoleHandlerForContentType($(t.id), $.kLSRolesAll, $(bundleId));
            console.log(t.id + ': ' + (status === 0 ? 'ok' : 'error ' + status));
            if (status !== 0) failed++;
        }
    }
    if (types.length === 0) throw new Error('no video type found');
    if (failed > 0) throw new Error(failed + ' of ' + types.length + ' types not set');
    return types.length + ' types open with ' + appPath;
}
