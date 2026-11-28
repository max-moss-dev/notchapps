// Copies the current kit (server/kit.js) into the example Artifact: node examples/sync-kit.js
const { readFileSync, writeFileSync } = require('node:fs');
const { join } = require('node:path');
const { notchKit } = require('../server/kit.js');

const file = join(__dirname, 'xpomodoro', 'artifact.html');
const block = /(\/\* NotchApps kit: get_notch_artifact_kit\. Do not edit\. \*\/\n)[\s\S]*?(\n<\/script>)/;
const page = readFileSync(file, 'utf8');
if (!block.test(page)) throw new Error('The kit block is missing from the example Artifact.');
writeFileSync(file, page.replace(block, (_, start, end) => `${start}${notchKit.toString()}${end}`));
