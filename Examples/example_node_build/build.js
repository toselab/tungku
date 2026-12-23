// example_node_build: writes public/built.txt. Run `npm run build` in this folder.
const fs = require('node:fs');
const path = require('node:path');

const text = [
  'example_node_build: ok',
  `Built by Node.js ${process.version} with npm ${process.env.npm_config_user_agent?.split(' ')[0].split('/')[1] ?? 'unknown'}`,
  `at ${new Date().toISOString()}`,
].join('\n');
fs.writeFileSync(path.join(__dirname, 'public', 'built.txt'), text + '\n');
console.log(text);
