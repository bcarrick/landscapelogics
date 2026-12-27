// Design Library, as in Landscape Logics for Mac (DesignLibrarySheet there): import a library pack, see the installed
// libraries, and place a preset or a CAD symbol at the site's center.
import { useMemo, useState } from 'react';
import { BookOpen, ChevronRight, Upload } from 'lucide-react';
import { Modal } from './Dialogs';
import { Button, SearchInput } from './kit';
import { store, useStore, addObjects, select } from '../app/store';
import { designPresets, importLibraryPack, placePreset, planSymbols, symbolMarkup, type DesignLibraryPack } from '../model/library';
import { pickFile } from '../app/persistence';

export function DesignLibraryDialog({ onClose }: { onClose: () => void }) {
  const project = useStore((s) => s.project);
  const [error, setError] = useState('');
  const [query, setQuery] = useState('');
  const center = { x: project.site.x + project.site.width / 2, y: project.site.y + project.site.depth / 2 };
  const libs = Object.values(project.designLibraries ?? {}).sort((a, b) => a.title.localeCompare(b.title));
  const presets = useMemo(() => {
    const q = query.trim().toLowerCase();
    return designPresets(project).filter((p) => !q || p.name.toLowerCase().includes(q));
  }, [project, query]);
  const symbols = useMemo(() => {
    const q = query.trim().toLowerCase();
    return planSymbols(project).filter((s) => !q || s.name.toLowerCase().includes(q));
  }, [project, query]);

  const importPack = async () => {
    const f = await pickFile('.json,application/json');
    if (!f) return;
    try {
      const pack = JSON.parse(await f.text()) as DesignLibraryPack;
      const next = importLibraryPack(store.get().project, pack);
      store.update((d) => {
        d.designLibraries = next.designLibraries as any;
        if (next.importedModels) d.importedModels = next.importedModels as any;
        if (next.importedMaterials) d.importedMaterials = next.importedMaterials as any;
      });
      setError('');
      store.toast(`Added the “${pack.title}” library`, 'success');
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  };

  return (
    <Modal title="Design Library" onClose={onClose} foot={<Button variant="primary" onClick={onClose}>Done</Button>}>
      <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
        <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
          <div className="grow">
            <SearchInput value={query} onChange={setQuery} placeholder="Filter presets and CAD symbols…" />
          </div>
          <Button icon={<Upload size={14} />} onClick={() => void importPack()}>
            Import Pack…
          </Button>
        </div>
        {error && (
          <div className="access-error" role="alert">
            {error}
          </div>
        )}
        <div className="ll-form-group">
          <div className="ll-form-group-head">Installed Libraries ({libs.length})</div>
          {libs.length === 0 ? (
            <div className="access-empty">None yet. Library packs add presets, CAD symbols, models, materials, and plant photos.</div>
          ) : (
            libs.map((l) => (
              <div className="access-row" key={l.title}>
                <span className="access-email">
                  <BookOpen size={12} /> {l.title}
                </span>
                <span className="muted">{l.attribution}</span>
              </div>
            ))
          )}
        </div>
        <div className="ll-form-group">
          <div className="ll-form-group-head">Presets ({presets.length})</div>
          {presets.length === 0 ? (
            <div className="access-empty">No presets match “{query}”.</div>
          ) : (
            presets.map((p, i) => (
              <button
                key={p.id + i}
                type="button"
                className="tool-row"
                style={{ justifyContent: 'space-between' }}
                onClick={() => {
                  const objs = placePreset(p, center);
                  addObjects(objs);
                  select(objs[0] ? [objs[0].id] : []);
                  onClose();
                }}
              >
                <span>{p.name}</span>
                <ChevronRight size={14} className="ll-row-chevron" aria-hidden="true" />
              </button>
            ))
          )}
        </div>
        <div className="ll-form-group">
          <div className="ll-form-group-head">CAD Symbols ({symbols.length})</div>
          {symbols.length === 0 ? (
            <div className="access-empty">No symbols match “{query}”.</div>
          ) : (
            symbols.map((s) => (
              <button
                key={s.id}
                type="button"
                className="tool-row"
                style={{ justifyContent: 'space-between' }}
                onClick={() => {
                  const m = symbolMarkup(s, center);
                  addObjects([m]);
                  select([m.id]);
                  onClose();
                }}
              >
                <span>{s.name}</span>
                <ChevronRight size={14} className="ll-row-chevron" aria-hidden="true" />
              </button>
            ))
          )}
        </div>
      </div>
    </Modal>
  );
}
