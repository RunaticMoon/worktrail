/* Reusable keyboard input-source snapshot/restore helper for maclab checks.
 * osascript -l JavaScript scripts/maclab/input-source-control.js current
 * osascript -l JavaScript scripts/maclab/input-source-control.js select <id>
 * osascript -l JavaScript scripts/maclab/input-source-control.js restore <id>
 * Only changes the active input source; never edits preferences or TCC.
 */
ObjC.import('Carbon');

function sourceID(source) {
    return ObjC.unwrap(ObjC.castRefToObject($.TISGetInputSourceProperty(source, $.kTISPropertyInputSourceID)));
}
function currentInputSourceID() {
    return sourceID($.TISCopyCurrentKeyboardInputSource());
}
function allInputSources() {
    var list = ObjC.castRefToObject($.TISCreateInputSourceList($.NSDictionary.dictionary, false));
    var sources = [];
    for (var index = 0; index < Number(list.count); index += 1) sources.push(list.objectAtIndex(index));
    return sources;
}
function selectInputSource(identifier) {
    var sources = allInputSources();
    for (var index = 0; index < sources.length; index += 1) {
        if (sourceID(sources[index]) !== identifier) continue;
        var status = Number($.TISSelectInputSource(sources[index]));
        if (status !== 0) throw new Error('INPUT_SOURCE_SELECT_FAILED');
        var current = currentInputSourceID();
        if (current !== identifier) throw new Error('INPUT_SOURCE_NOT_ACTIVE');
        return current;
    }
    throw new Error('INPUT_SOURCE_NOT_FOUND');
}

function run(args) {
    try {
        if (args.length === 1 && args[0] === 'current') return currentInputSourceID();
        if ((args.length === 2) && (args[0] === 'select' || args[0] === 'restore')) {
            var identifier = args[1];
            if (!/^[A-Za-z0-9._-]+$/.test(identifier)) throw new Error('INPUT_SOURCE_ID');
            return JSON.stringify({ok: true, action: args[0], selected: selectInputSource(identifier)});
        }
        throw new Error('ARGUMENTS');
    } catch (error) {
        var code = /^[A-Z][A-Za-z0-9_]*$/.test(error.message || '') ? error.message : 'INPUT_SOURCE_FAILED';
        console.log(JSON.stringify({ok: false, error: code}));
        throw new Error(code);
    }
}
