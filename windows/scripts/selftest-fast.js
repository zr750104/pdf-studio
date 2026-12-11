// 自動テストを組に分けて同時に流し、結果をまとめて出す（3 言語を順に流すと約 19 分かかるため）。
// 使い方: node scripts/selftest-fast.js            … すべての組（3 言語 × 4 組を同時に）
//         node scripts/selftest-fast.js ja-a en-c  … 名前を指定した組だけ
// 組ごとに設定の保存場所（PDFSTUDIO_TEST_SHARD）と出力先（PDFSTUDIO_TEST_OUT）を分けるので、同時に起動できる。
// クリップボードを使うテスト（スクリーンショット）は 1 つの組だけに入れる（同時に使うと元に戻す中身が混ざる）
const { spawn } = require('child_process');
const path = require('path');
const os = require('os');

const ROOT = path.join(__dirname, '..');
const ELECTRON = require(path.join(ROOT, 'node_modules', 'electron'));

/**
 * 組：名前・言語・流すテスト（renderer/selftest.js の GROUPS。カンマ区切り、main は最後の大きなまとまり）。
 * どの組も 30〜45 秒ほどになるよう、1 回ずつ測った時間で分けた（どの組も最初に画面のテスト uiTests を約 8 秒流す）。
 * 3 言語とも全部のテストを流す。スクリーンショット（クリップボードを使う）は日本語の組だけ
 */
const GROUPS = [
  { key: 'a', only: 'layout,sharp,tabs,bgtab,attach' },
  { key: 'b', only: 'session' },
  { key: 'c', only: 'overlay,pageedit,rotation,measure,measurelabel' },
  { key: 'd', only: 'snapshot,tiff,tiffpixel,scan,i18n,thai,link,errorlog,batch,main' }
];
const SHARDS = ['ja', 'en', 'th'].flatMap((lang) => GROUPS.map((g) => ({
  name: `${lang}-${g.key}`, lang,
  only: lang === 'ja' ? g.only : g.only.replace('snapshot,', '')
})));

function runShard(sh) {
  return new Promise((resolve) => {
    const t0 = Date.now();
    const env = {
      ...process.env,
      PDFSTUDIO_LANG: sh.lang,
      PDFSTUDIO_ONLY: sh.only,
      PDFSTUDIO_TEST_SHARD: sh.name,
      PDFSTUDIO_TEST_OUT: path.join(os.tmpdir(), `pdfstudio-test-${sh.name}`)
    };
    const p = spawn(ELECTRON, ['.', '--selftest'], { cwd: ROOT, env });
    let out = '';
    p.stdout.on('data', (d) => { out += d; });
    p.stderr.on('data', (d) => { out += d; });
    p.on('close', (code) => resolve({ ...sh, code, out, sec: Math.round((Date.now() - t0) / 1000) }));
  });
}

(async () => {
  const want = process.argv.slice(2);
  const list = want.length ? SHARDS.filter((s) => want.includes(s.name)) : SHARDS;
  const t0 = Date.now();
  // 同時に動かす数（多すぎると重くなり、待ち時間の短いテストが落ちる）。PDFSTUDIO_TEST_JOBS で変えられる
  const jobs = Math.max(1, +process.env.PDFSTUDIO_TEST_JOBS || 6);
  const results = new Array(list.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(jobs, list.length) }, async () => {
    while (next < list.length) { const k = next++; results[k] = await runShard(list[k]); }
  }));
  let fails = 0, oks = 0;
  const missing = new Set();
  for (const r of results) {
    const ok = (r.out.match(/^✅/gm) || []).length;
    const ng = r.out.split('\n').filter((l) => l.startsWith('❌'));
    oks += ok;
    fails += ng.length + (r.code !== 0 && !ng.length ? 1 : 0);
    // 未翻訳の文字列（言語ごと）
    const m = r.out.match(/未翻訳 \d+ 件:\n([\s\S]*?)(\n\n|$)/);
    if (m) for (const s of m[1].split('\n').filter(Boolean)) missing.add(`${r.lang}: ${s}`);
    console.log(`${r.name}（${r.lang}）${r.sec} 秒  ✅ ${ok}  ❌ ${ng.length}${r.code !== 0 && !ng.length ? `  終了コード ${r.code}` : ''}`);
    for (const l of ng) console.log(`  ${l}`);
    if (!ok) console.log(r.out.split('\n').slice(-8).map((l) => `  | ${l}`).join('\n'));
  }
  if (missing.size) console.log(`未翻訳: ${[...missing].join(' / ')}`);
  console.log(`\n合計 ✅ ${oks}  ❌ ${fails}  （${Math.round((Date.now() - t0) / 1000)} 秒）`);
  process.exit(fails ? 1 : 0);
})();
