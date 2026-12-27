// Construction stage panel: markup layers & tools, page layout, exports.
import { Eye, EyeOff, Lock, Unlock, Plus, Trash2, Type, Ruler, MessageSquare, PenLine, Square, Circle, Cloud, Shapes, Scissors, Crosshair, MousePointer2, FileDown, Printer, Image as ImageIcon, FileCode, Box } from 'lucide-react';
import { store, useStore, addObjects, type ToolId } from '../app/store';
import { newIrrigationPipe, newSprinkler, newIrrigationValve } from '../model/defaults';
import { startDrawing } from '../app/tools';
import { Section, Row, Button, Segmented, Select, TextInput, ColorInput, cx, LengthInput, NumberInput, Toggle, ViewTransition, requestConfirm, requestPrompt } from '../ui/kit';
import { MARKUP_SYMBOLS } from '../plan/render';
import { PAPER, SCALES } from './pages';
import { exportPDF, exportPagePNG, printPages } from './pdf';
import { exportDXF } from './dxf';
import { downloadBlob, safeName, pickFile, readFileAsDataURL } from '../app/persistence';
import { uid } from '../lib/random';
import type { PageBlock, PageBlockKind, PaperSize } from '../model/types';
import { viewport } from '../three/Viewport3D';

function Tool(p: { tool: ToolId; icon: React.ReactNode; label: string }) {
  const tool = useStore((s) => s.tool);
  return (
    <button className={cx('tool-btn', tool === p.tool && 'active')} onClick={() => startDrawing(p.tool, null)}>
      {p.icon}
      {p.label}
    </button>
  );
}

export function ConstructionPanel() {
  const view = useStore((s) => s.constructionView);
  return (
    <div>
      <div className="panel-sub">Mark up utilities, dimensions and notes, then lay out and print build-ready plan sheets.</div>
      <div style={{ padding: '0 14px 10px' }}>
        <Segmented
          layoutId="construction-tabs-pill"
          value={view}
          onChange={(v) => store.set({ constructionView: v, tool: 'select' })}
          options={[
            { value: 'markup', label: 'Markup' },
            { value: 'pages', label: 'Page layout' },
          ]}
        />
      </div>
      <ViewTransition viewKey={view}>
        {view === 'markup' ? <Markup /> : <Pages />}
      </ViewTransition>
      <Exports />
    </div>
  );
}

function Markup() {
  const layers = useStore((s) => s.project.layers);
  const active = useStore((s) => s.activeLayer);
  const symbol = useStore((s) => s.toolOpts.symbol ?? 'outlet');
  const textValue = useStore((s) => s.toolOpts.textValue ?? 'Note');
  return (
    <>
      <Section title="Layers">
        {layers.map((l, i) => (
          <div key={l.id} className={cx('layer-row', active === l.id && 'active')}>
            <span className="layer-swatch" style={{ background: l.color }} />
            <span className="grow" style={{ cursor: 'pointer' }} onClick={() => store.set({ activeLayer: l.id })}>
              {l.name}
              {l.lineLabel ? ` (${l.lineLabel})` : ''}
            </span>
            <input type="color" value={l.color} style={{ width: 22, height: 20, border: 0, padding: 0 }} onChange={(e) => store.update((p) => void (p.layers[i].color = e.target.value))} />
            <button className="icon-btn" onClick={() => store.update((p) => void (p.layers[i].visible = !p.layers[i].visible))} aria-label="Toggle visibility">
              {l.visible ? <Eye size={14} /> : <EyeOff size={14} />}
            </button>
            <button className="icon-btn" onClick={() => store.update((p) => void (p.layers[i].locked = !p.layers[i].locked))} aria-label="Toggle lock">
              {l.locked ? <Lock size={14} /> : <Unlock size={14} />}
            </button>
          </div>
        ))}
        <Button
          small
          icon={<Plus size={14} />}
          onClick={() => {
            void requestPrompt({
              title: 'New markup layer',
              label: 'Layer name',
              defaultValue: 'New layer',
              confirmLabel: 'Add layer',
            }).then((name) => {
              if (!name?.trim()) return;
              const id = uid('ly');
              store.update((p) => void p.layers.push({ id, name: name.trim(), color: '#495057', visible: true, locked: false, dash: 'solid' }));
              store.set({ activeLayer: id });
            });
          }}
        >
          Add layer
        </Button>
      </Section>
      <Section title="Markup tools">
        <div className="tool-grid cols-4">
          <Tool tool="select" icon={<MousePointer2 size={18} />} label="Select" />
          <Tool tool="markup-line" icon={<PenLine size={18} />} label="Line / run" />
          <Tool tool="dimension" icon={<Ruler size={18} />} label="Dimension" />
          <Tool tool="text" icon={<Type size={18} />} label="Text" />
          <Tool tool="callout" icon={<MessageSquare size={18} />} label="Callout" />
          <Tool tool="symbol" icon={<Shapes size={18} />} label="Symbol" />
          <Tool tool="markup-rect" icon={<Square size={18} />} label="Box" />
          <Tool tool="markup-circle" icon={<Circle size={18} />} label="Circle" />
          <Tool tool="markup-cloud" icon={<Cloud size={18} />} label="Revision cloud" />
          <Tool tool="section" icon={<Scissors size={18} />} label="Cross section" />
          <Tool tool="triangulate" icon={<Crosshair size={18} />} label="A/B layout" />
          <Tool tool="measure3d" icon={<Box size={18} />} label="3D measure" />
        </div>
        <Row label="Text">
          <TextInput value={textValue} onChange={(v) => store.set((s) => ({ toolOpts: { ...s.toolOpts, textValue: v } }))} />
        </Row>
        <Row label="Symbol">
          <Select value={symbol} onChange={(v) => store.set((s) => ({ toolOpts: { ...s.toolOpts, symbol: v } }))} options={MARKUP_SYMBOLS.map((s) => ({ value: s.id, label: s.label }))} />
        </Row>
        <div className="tip">Lines drawn on the Electrical, Plumbing, Gas or Irrigation layers get the layer's label and line style and are totaled in Smart Data. A/B layout adds dimensions from two reference points to every corner of the shapes you click.</div>
      </Section>
      <Section title="Irrigation layout">
        <div className="btn-row">
          <Button
            small
            icon={<Plus size={14} />}
            onClick={() => {
              const s = store.get().project.site;
              const cx = s.x + s.width / 2;
              const cy = s.y + s.depth / 2;
              addObjects([newIrrigationPipe([{ x: cx - 4, y: cy }, { x: cx + 4, y: cy }])]);
            }}
          >
            Add Pipe
          </Button>
          <Button
            small
            icon={<Plus size={14} />}
            onClick={() => {
              const s = store.get().project.site;
              addObjects([newSprinkler(s.x + s.width / 2, s.y + s.depth / 2)]);
            }}
          >
            Add Sprinkler
          </Button>
          <Button
            small
            icon={<Plus size={14} />}
            onClick={() => {
              const s = store.get().project.site;
              addObjects([newIrrigationValve(s.x + s.width / 2, s.y + s.depth / 2)]);
            }}
          >
            Add Valve
          </Button>
        </div>
        <div className="tip">Select a sprinkler head to adjust coverage radius, bearing, sweep angle, and GPM flow. All irrigation items export to the DXF IRRIGATION layer and Smart Data.</div>
      </Section>
    </>
  );
}

const BLOCK_KINDS: { kind: PageBlockKind; label: string; w: number; h: number }[] = [
  { kind: 'plan', label: 'Plan view', w: 8, h: 6 },
  { kind: 'title', label: 'Title block', w: 3, h: 4 },
  { kind: 'north', label: 'North arrow', w: 1.2, h: 1.2 },
  { kind: 'scale', label: 'Scale bar', w: 2, h: 0.8 },
  { kind: 'plant-legend', label: 'Plant legend', w: 3.5, h: 4 },
  { kind: 'object-legend', label: 'Object legend', w: 5, h: 2.5 },
  { kind: 'data', label: 'Quantities table', w: 5, h: 5 },
  { kind: 'section', label: 'Cross section', w: 8, h: 3 },
  { kind: 'render', label: '3D view', w: 5, h: 3.2 },
  { kind: 'image', label: 'Image', w: 3, h: 3 },
  { kind: 'text', label: 'Notes', w: 3.5, h: 2.5 },
];

function Pages() {
  const pages = useStore((s) => s.project.pages);
  const units = useStore((s) => s.config.units);
  const activeId = useStore((s) => s.activePage) ?? pages[0]?.id;
  const blockId = useStore((s) => s.toolOpts.activeBlock as string | undefined);
  const pi = Math.max(0, pages.findIndex((p) => p.id === activeId));
  const page = pages[pi];
  const sections = useStore((s) => s.project.objects.filter((o) => o.type === 'section'));
  if (!page) return null;
  const bi = page.blocks.findIndex((b) => b.id === blockId);
  const block = bi >= 0 ? page.blocks[bi] : null;
  const upB = (fn: (b: PageBlock) => void) => store.update((p) => void fn(p.pages[pi].blocks[bi]));
  const metric = units === 'metric';
  const paperUnit = metric ? 'mm' : 'in';
  const toPaper = (inches: number) => (metric ? Math.round(inches * 25.4 * 10) / 10 : Math.round(inches * 100) / 100);
  const fromPaper = (val: number) => (metric ? val / 25.4 : val);
  const paperStep = metric ? 2 : 0.1;
  return (
    <>
      <Section title="Page">
        <Row label="Name">
          <TextInput value={page.name} onChange={(v) => store.update((p) => void (p.pages[pi].name = v))} />
        </Row>
        <Row label="Paper">
          <Select value={page.size} onChange={(v) => store.update((p) => void (p.pages[pi].size = v as PaperSize))} options={Object.entries(PAPER).map(([k, v]) => ({ value: k as PaperSize, label: v.label }))} />
        </Row>
        <Row label="Orientation">
          <Segmented value={page.orientation} onChange={(v) => store.update((p) => void (p.pages[pi].orientation = v))} options={[{ value: 'landscape', label: 'Landscape' }, { value: 'portrait', label: 'Portrait' }]} />
        </Row>
        <div className="btn-row">
          <Button
            small
            icon={<Plus size={14} />}
            onClick={() => {
              const id = uid('pg');
              store.update((p) => void p.pages.push({ id, name: `Sheet ${p.pages.length + 1}`, size: page.size, orientation: page.orientation, blocks: [{ id: uid('b'), kind: 'title', x: 13.4, y: 0.5, w: 3.1, h: 4.2, props: {} }] }));
              store.set({ activePage: id });
            }}
          >
            New page
          </Button>
          <Button
            small
            onClick={() => {
              const id = uid('pg');
              store.update((p) => void p.pages.push({ ...JSON.parse(JSON.stringify(page)), id, name: page.name + ' copy' }));
              store.set({ activePage: id });
            }}
          >
            Duplicate
          </Button>
          {pages.length > 1 && (
            <Button
              small
              variant="danger"
              icon={<Trash2 size={14} />}
              onClick={() => {
                void requestConfirm({
                  title: `Delete "${page.name}"?`,
                  message: 'This removes the sheet and all blocks laid out on it.',
                  confirmLabel: 'Delete sheet',
                  danger: true,
                }).then((ok) => {
                  if (!ok) return;
                  store.update((p) => void p.pages.splice(pi, 1));
                  store.set({ activePage: null });
                });
              }}
            >
              Delete
            </Button>
          )}
        </div>
      </Section>
      <Section title="Add to page">
        <div className="tool-grid">
          {BLOCK_KINDS.map((b) => (
            <button
              key={b.kind}
              className="tool-btn"
              onClick={() => {
                const id = uid('b');
                store.update((p) => void p.pages[pi].blocks.push({ id, kind: b.kind, x: 0.6, y: 0.6, w: b.w, h: b.h, props: b.kind === 'plan' ? { scale: 0, style: 'color' } : b.kind === 'text' ? { title: 'NOTES', text: 'All work to comply with local codes.' } : {} }));
                store.set((s) => ({ toolOpts: { ...s.toolOpts, activeBlock: id } }));
              }}
            >
              {b.label}
            </button>
          ))}
        </div>
      </Section>
      {block && (
        <Section title={`Selected: ${BLOCK_KINDS.find((k) => k.kind === block.kind)?.label ?? block.kind}`}>
          <Row label={`Position X (${paperUnit})`}>
            <NumberInput value={toPaper(block.x)} step={paperStep} onChange={(v) => upB((b) => void (b.x = fromPaper(v)))} />
          </Row>
          <Row label={`Position Y (${paperUnit})`}>
            <NumberInput value={toPaper(block.y)} step={paperStep} onChange={(v) => upB((b) => void (b.y = fromPaper(v)))} />
          </Row>
          <Row label={`Width (${paperUnit})`}>
            <NumberInput value={toPaper(block.w)} step={paperStep} min={toPaper(0.3)} onChange={(v) => upB((b) => void (b.w = Math.max(0.3, fromPaper(v))))} />
          </Row>
          <Row label={`Height (${paperUnit})`}>
            <NumberInput value={toPaper(block.h)} step={paperStep} min={toPaper(0.3)} onChange={(v) => upB((b) => void (b.h = Math.max(0.3, fromPaper(v))))} />
          </Row>
          {block.kind === 'plan' && (
            <>
              <Row label="Scale">
                <Select value={String(block.props.scale ?? 0)} onChange={(v) => upB((b) => void (b.props.scale = Number(v)))} options={SCALES.map((s) => ({ value: String(s.v), label: s.label }))} />
              </Row>
              <Row label="Style">
                <Segmented value={(block.props.style as string) ?? 'color'} onChange={(v) => upB((b) => void (b.props.style = v))} options={[{ value: 'color', label: 'Artistic color' }, { value: 'bw', label: 'Black & white' }]} />
              </Row>
              <Row label="Dimensions">
                <Toggle value={!!block.props.showDims} onChange={(v) => upB((b) => void (b.props.showDims = v))} />
              </Row>
              <Row label="Area labels">
                <Toggle value={block.props.showLabels !== false} onChange={(v) => upB((b) => void (b.props.showLabels = v))} />
              </Row>
              <Row label="Contours">
                <Toggle value={block.props.contours !== false} onChange={(v) => upB((b) => void (b.props.contours = v))} />
              </Row>
              <Row label="Background image">
                <Toggle value={!!block.props.background} onChange={(v) => upB((b) => void (b.props.background = v))} />
              </Row>
              <Row label="Center X">
                <LengthInput value={(block.props.cx as number) ?? 0} onChange={(v) => upB((b) => void (b.props.cx = v))} />
              </Row>
              <Row label="Center Y">
                <LengthInput value={(block.props.cy as number) ?? 0} onChange={(v) => upB((b) => void (b.props.cy = v))} />
              </Row>
              <Button small onClick={() => upB((b) => void (delete b.props.cx, delete b.props.cy))}>
                Re-center on site
              </Button>
            </>
          )}
          {block.kind === 'plant-legend' && (
            <Row label="Symbols">
              <Segmented value={(block.props.style as string) ?? 'bw'} onChange={(v) => upB((b) => void (b.props.style = v))} options={[{ value: 'bw', label: 'B&W' }, { value: 'color', label: 'Color' }]} />
            </Row>
          )}
          {block.kind === 'section' && (
            <>
              <Row label="Section">
                <Select value={String(block.props.sectionId ?? '')} onChange={(v) => upB((b) => void (b.props.sectionId = v))} options={[{ value: '', label: 'First section' }, ...sections.map((s) => ({ value: s.id, label: `Section ${(s as any).label}` }))]} />
              </Row>
              <Row label="Vertical exaggeration">
                <NumberInput value={Number(block.props.exaggeration ?? 1)} min={1} max={10} step={0.5} onChange={(v) => upB((b) => void (b.props.exaggeration = v))} />
              </Row>
            </>
          )}
          {block.kind === 'text' && (
            <>
              <Row label="Title">
                <TextInput value={String(block.props.title ?? '')} onChange={(v) => upB((b) => void (b.props.title = v))} />
              </Row>
              <Row label="Text">
                <TextInput multiline value={String(block.props.text ?? '')} onChange={(v) => upB((b) => void (b.props.text = v))} />
              </Row>
            </>
          )}
          {block.kind === 'image' && (
            <Button
              small
              icon={<ImageIcon size={14} />}
              onClick={async () => {
                const f = await pickFile('image/*');
                if (f) {
                  const url = await readFileAsDataURL(f);
                  upB((b) => void (b.props.image = url));
                }
              }}
            >
              Choose image
            </Button>
          )}
          {block.kind === 'render' && (
            <Button
              small
              icon={<Box size={14} />}
              onClick={async () => {
                if (!viewport) return;
                const c = await viewport.capture(Math.round(block.w * 150), Math.round(block.h * 150));
                const url = c.toDataURL('image/jpeg', 0.9);
                upB((b) => void (b.props.image = url));
              }}
            >
              Capture 3D view
            </Button>
          )}
          <Button
            small
            variant="danger"
            icon={<Trash2 size={14} />}
            onClick={() => {
              store.update((p) => void p.pages[pi].blocks.splice(bi, 1));
              store.set((s) => ({ toolOpts: { ...s.toolOpts, activeBlock: undefined } }));
            }}
          >
            Remove block
          </Button>
        </Section>
      )}
    </>
  );
}

function Exports() {
  const pages = useStore((s) => s.project.pages);
  const activeId = useStore((s) => s.activePage) ?? pages[0]?.id;
  const page = pages.find((p) => p.id === activeId) ?? pages[0];
  const name = useStore((s) => s.project.name);
  return (
    <Section title="Print & export">
      <div className="btn-row">
        <Button small icon={<FileDown size={14} />} onClick={() => exportPDF(pages)}>
          PDF (all pages)
        </Button>
        <Button small icon={<Printer size={14} />} onClick={() => printPages(pages)}>
          Print
        </Button>
        {page && (
          <Button small icon={<ImageIcon size={14} />} onClick={() => exportPagePNG(page)}>
            Page PNG
          </Button>
        )}
        {page && (
          <Button small icon={<ImageIcon size={14} />} onClick={() => exportPagePNG(page, 200, 'jpg')}>
            Page JPG
          </Button>
        )}
        <Button small icon={<FileCode size={14} />} onClick={() => downloadBlob(new Blob([exportDXF(store.get().project)], { type: 'application/dxf' }), `${safeName(name)}.dxf`)}>
          AutoCAD DXF
        </Button>
      </div>
    </Section>
  );
}
