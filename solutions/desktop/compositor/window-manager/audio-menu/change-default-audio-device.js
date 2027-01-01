#!/usr/bin/env node
const { execSync } = require('child_process');
const { GetWPCTLStatus } = require('./audio-devices.js');

exports.UpdateDefaultAudioDevice = async function (options) {
    const raw = execSync(`wpctl set-default ${options.id}`);
    console.log(raw.toString());
    return true;
};

async function pickDefaultDevice({ filter, prompt }, options) {
    const wpctlStatus = await GetWPCTLStatus({ filter });
    let devices = wpctlStatus.devices.map(device => ({
        ...device,
        isDefault: device.id === wpctlStatus.default
    }));

    if (options.showDefault === 'false') {
        devices = devices.filter(device => !device.isDefault);
    }

    const deviceStrings = devices.map(device => `${device.isDefault ? '* ':'  '}${device.id}. ${device.name}`);
    const maxLength = Math.max(...deviceStrings.map(str => str.length));
    const numDevices = deviceStrings.length;

    const dynamicWidth = Math.min(Math.max(250, maxLength * 8 + 40), 600);

    const dynamicHeight = Math.min(Math.max(150, numDevices * 30 + 80), 400);

    let wofiOutput;
    try {
        wofiOutput = execSync(`wofi -d --prompt "${prompt}" --width ${dynamicWidth} --height ${dynamicHeight}`, {
            input: deviceStrings.join('\n')
        }).toString();
    } catch (e) {
        console.error(e);
        return null;
    }
    const selectedId = wofiOutput.match(/(\d+)\. /)?.[1];
    const selected = devices.find(device => device.id === selectedId);
    if (!selected) return null;

    if (!selected.isDefault) {
        execSync(`wpctl set-default ${selected.id}`);
    }
    return { id: selected.id, name: selected.name };
}

exports.WofiListAudioDevices = options =>
    pickDefaultDevice({ filter: 'Audio.Sinks', prompt: 'Output' }, options);

exports.WofiListMicrophones = options =>
    pickDefaultDevice({ filter: 'Audio.Sources', prompt: 'Microphone' }, options);

if (require.main === module) {
    const MODULE = process.argv[2];
    console.log(MODULE);
    const FLAGS = process.argv.slice(2);
    let options = {};
    if (FLAGS.includes('--help')) {
        console.log(`
    Usage: audio-devices.js [module] [options]
    Modules:
      ${Object.keys(exports).join('\n      ')}
    Flags:
      --help: Display this help message
      -o, --options: Options for the module (e.g. audio-devices.js wofi-list-audio-devices -o '{"showDefault":"false"}')
    `);
        process.exit(0);
    }

    if (FLAGS.includes('-o') || FLAGS.includes('--options')) {
        const optionsIndex = FLAGS.indexOf('-o') !== -1 ? FLAGS.indexOf('-o') : FLAGS.indexOf('--options');
        options = JSON.parse(FLAGS[optionsIndex + 1]);
    }

    const module = exports[MODULE];
    module(options).then(d => console.log(JSON.stringify(d, null, 2)));
}
