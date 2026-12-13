// Walls in the Walls stage: retaining walls with backfill stand on the ground they retain, gates come out of the
// estimate's wall and fence lengths and are priced each, and a hedge leaves its gate openings out.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { newProject, newWall } from '../../src/model/defaults';
import { SiteModel } from '../../src/model/site';
import { computeEstimate } from '../../src/data/smartData';
import type { WallObj } from '../../src/model/types';

const FT = 0.3048;
const line = [{ x: 5, y: 10 }, { x: 20, y: 10 }] as WallObj['points'];

test('a backfilled retaining wall stands on the ground, and the backfill meets its top', () => {
  for (const follow of ['step', 'slope', 'level'] as const) {
    const p = newProject('TEST walls');
    const w = newWall(line, 'retaining');
    w.follow = follow;
    w.retain.backfill = true;
    w.baseElevation = 0.1;
    p.objects.push(w);
    const site = new SiteModel(p);
    for (const x of [6, 12, 19]) {
      assert.ok(Math.abs(site.wallBaseAt(w, x, 10) - (site.terrain.baseAt(x, 10) + 0.1)) < 1e-6, `${follow}: wall base at x=${x}`);
      // just inside the high (left) side the ground is raised most of the way to the wall top, and never past it
      const top = site.wallBaseAt(w, x, 10) + w.height;
      const fill = site.terrain.heightAt(x, 10.3);
      assert.ok(fill > site.terrain.baseAt(x, 10.3) + w.height * 0.5 && fill <= top, `${follow}: backfill height at x=${x}`);
      // the low side is left alone
      assert.ok(Math.abs(site.terrain.heightAt(x, 9.3) - site.terrain.baseAt(x, 9.3)) < 1e-6);
    }
  }
});

test('gates come out of the fence and wall lengths in the estimate and are priced each', () => {
  const p = newProject('TEST gates');
  const fence = newWall(line, 'fence');
  fence.gates.push({ id: 'g1', position: 5, width: 4 * FT, style: 'single' }, { id: 'g2', position: 10, width: 3 * FT, style: 'opening' });
  const wall = newWall([{ x: 5, y: 20 }, { x: 20, y: 20 }] as WallObj['points'], 'wall');
  wall.gates.push({ id: 'g3', position: 7, width: 4 * FT, style: 'double' });
  p.objects.push(fence, wall);
  const est = computeEstimate(p, new SiteModel(p));
  const qty = (k: string) => est.find((l) => l.key === k)?.qty ?? 0;
  const len = 15 / FT;
  assert.equal(qty('fence:lf'), Math.round((len - 7) * 10) / 10);
  assert.equal(qty('wall:face'), Math.round(((len - 4) * wall.height) / FT * 10) / 10);
  assert.equal(qty('wall:cap'), Math.round((len - 4) * 10) / 10);
  assert.equal(qty('fence:gate'), 2);
});
