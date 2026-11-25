import { checkConnection } from './db.js';

async function main() {
  const result = await checkConnection();
  console.log('DB CONNECTION RESULT:', result);
  process.exit(0);
}

main();
