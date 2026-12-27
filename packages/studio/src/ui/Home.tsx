import { useEffect, useMemo, useRef, useState } from 'react';
import {
  Clock,
  Folder,
  FolderOpen,
  FilePlus2,
  Sparkles,
  Upload,
  Settings,
  Camera,
  Monitor,
  Download,
  ChevronLeft,
  ChevronRight,
  ArrowUp,
  ExternalLink,
  RefreshCw,
  Image as ImageIcon,
  Users,
  LayoutGrid,
  Smartphone,
  Inbox,
  Trash2,
} from 'lucide-react';
import { store } from '../app/store';
import {
  listProjects,
  loadProject,
  latestAutosave,
  parseProjectText,
  openAndKeep,
  onProjectListChange,
  type ProjectMeta,
} from '../app/persistence';
import { listClients, onClientListChange } from '../crm/clients';
import type { ClientRecord } from '../crm/types';
import { PipelineView } from '../crm/PipelineView';
import { ClientDirectory } from '../crm/ClientDirectory';
import { TrashView } from './TrashView';
import { listTrash, onTrashChange, purgeExpiredTrash } from '../app/trash';
import { importFlow, newProjectFlow } from '../app/commands';
import {
  isTauri,
  listQuickFoldersNative,
  listDirectoryEntriesNative,
  readProjectFileNative,
  openInExplorerNative,
  type QuickFolder,
  type DirEntryInfo,
} from '@landscapelogics/platform';
import { buildDemoProject } from '../demo/demo';
import { IconButton, SearchInput, EmptyState, ProjectGridSkeleton, SpringPill, ViewTransition, cx } from './kit';
import { BrandMark } from './BrandMark';
import { useFeature } from '../app/featureState';
import { AssistantsButton } from '../agent/AssistantsMenu';
import { edition } from '@landscapelogics/edition';
import { useMobileLayout } from './device';
import { ImageGrid, ImageViewer, Thumb } from './FolderImages';

function fmtBytes(n: number) {
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / (1024 * 1024)).toFixed(1)} MB`;
}

function fmtDate(ms: number) {
  if (!ms) return '';
  try {
    return new Date(ms).toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: 'numeric' });
  } catch {
    return '';
  }
}

function folderIcon(id: string) {
  switch (id) {
    case 'captures':
      return <Camera size={15} />;
    case 'desktop':
      return <Monitor size={15} />;
    case 'downloads':
      return <Download size={15} />;
    default:
      return <Folder size={15} />;
  }
}

function baseName(p: string) {
  const clean = p.replace(/[\\/]+$/, '');
  const parts = clean.split(/[\\/]/);
  return parts[parts.length - 1] || p;
}

function parentDir(p: string) {
  const clean = p.replace(/[\\/]+$/, '');
  const idx = Math.max(clean.lastIndexOf('/'), clean.lastIndexOf('\\'));
  if (idx <= 0) return clean;
  const par = clean.slice(0, idx);
  return /^[A-Za-z]:$/.test(par) ? par + '\\' : par;
}

const PROJECT_FILE = /\.(landscapelogics|gwnative|json)$/i;

/** First-run welcome: shown instead of an empty project list. */
function Welcome() {
  const capture = useFeature('propertyCapture');
  const mobile = useMobileLayout();
  return (
    <div className="welcome">
      <div className="welcome-art" aria-hidden="true">
        <svg viewBox="0 0 220 120" width="220" height="120">
          <defs>
            <linearGradient id="wsky" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0" stopColor="#2c4a3b" />
              <stop offset="1" stopColor="#1b2420" />
            </linearGradient>
          </defs>
          <rect x="0" y="0" width="220" height="120" rx="16" fill="url(#wsky)" />
          <circle cx="172" cy="30" r="12" fill="#f3d98b" opacity="0.9" />
          <path d="M0 92 Q60 70 120 86 T220 80 V120 H0Z" fill="#3f755c" />
          <path d="M0 104 Q70 90 140 102 T220 98 V120 H0Z" fill="#2f5c47" />
          <rect x="70" y="58" width="52" height="30" rx="2" fill="#d9e2dc" />
          <path d="M64 60 L96 40 L128 60Z" fill="#8aa596" />
          <rect x="90" y="72" width="11" height="16" fill="#3a4a43" />
          <rect x="132" y="88" width="40" height="10" rx="2" fill="#c7b89a" />
          <circle cx="44" cy="74" r="14" fill="#6fa36f" />
          <rect x="42" y="84" width="4" height="10" fill="#5a4636" />
          <circle cx="186" cy="80" r="9" fill="#7fb17a" />
        </svg>
      </div>
      <h2>Design your first outdoor space</h2>
      <p>
        {mobile
          ? 'Projects you design on a computer show up here, ready to view and present. You can also pull in a property from its address or explore a finished sample.'
          : 'Start from a blank lot, pull in a real property from its address, or explore a finished sample. Everything saves automatically.'}
      </p>
      <div className="welcome-actions">
        {!mobile && (
          <button className="btn btn-primary btn-lg" onClick={newProjectFlow}>
            <FilePlus2 size={16} /> New project
          </button>
        )}
        {capture && (
          <button className="btn btn-lg" onClick={() => store.set({ dialog: { kind: 'property-capture' } })}>
            <Camera size={16} /> Start from an address
          </button>
        )}
        <button className="btn btn-lg" onClick={() => store.loadProject(buildDemoProject(), { notSaved: true })}>
          <Sparkles size={16} /> Explore the sample
        </button>
      </div>
      <div className="welcome-hint">
        <Upload size={13} /> Have a <code>.landscapelogics</code> file? Drop it anywhere on this page, or{' '}
        <button className="link-btn" onClick={() => void importFlow()}>
          open a file
        </button>
        .
      </div>
    </div>
  );
}

export function Home() {
  const [recents, setRecents] = useState<ProjectMeta[]>([]);
  const [loaded, setLoaded] = useState(false);
  const mobile = useMobileLayout();
  const [dragging, setDragging] = useState(false);
  const dragDepth = useRef(0);
  const [clients, setClients] = useState<ClientRecord[]>([]);
  const [trashCount, setTrashCount] = useState(0);
  const [quickFolders, setQuickFolders] = useState<QuickFolder[]>([]);
  const [chosenNav, setActiveNav] = useState<'recents' | 'clients' | 'leads' | 'field-visits' | 'trash' | string>('recents');
  const capture = useFeature('propertyCapture');
  const estimates = useFeature('estimates');
  const fieldVisitsOn = useFeature('fieldVisits');
  const assistants = useFeature('assistants');
  // A view whose feature was just switched off in Settings falls back to the project list.
  const activeNav =
    ((chosenNav === 'clients' || chosenNav === 'leads') && !estimates) || (chosenNav === 'field-visits' && !fieldVisitsOn) ? 'recents' : chosenNav;
  // A constant per app, so the hook is always called (or never) in the same order.
  const fieldInbox = edition.fieldVisits?.useInbox(recents) ?? null;
  const newVisits = fieldInbox?.newCount ?? 0;
  const leadsInbox = edition.leads?.useInbox() ?? null;
  const newLeads = leadsInbox?.newCount ?? 0;
  const AccountChip = edition.AccountChip;
  const [dirPath, setDirPath] = useState<string | null>(null);
  const [history, setHistory] = useState<string[]>([]);
  const [entries, setEntries] = useState<DirEntryInfo[]>([]);
  const [loadingDir, setLoadingDir] = useState(false);
  const [selectedPath, setSelectedPath] = useState<string | null>(null);
  const [query, setQuery] = useState('');
  const [viewerIndex, setViewerIndex] = useState<number | null>(null);

  const refreshAll = () => {
    void listProjects().then((list) => {
      setRecents(list);
      setLoaded(true);
    });
    void listClients().then(setClients);
    void listTrash().then((list) => setTrashCount(list.length)).catch(() => undefined);
  };

  useEffect(() => {
    // Anything in the Trash longer than 30 days goes for good (signed in, the account's Trash does this too).
    void purgeExpiredTrash().catch(() => undefined);
  }, []);

  useEffect(() => {
    refreshAll();
    const unsubscribeProjects = onProjectListChange(refreshAll);
    const unsubscribeClients = onClientListChange(refreshAll);
    const unsubscribeTrash = onTrashChange(refreshAll);
    if (isTauri()) {
      listQuickFoldersNative()
        .then(setQuickFolders)
        .catch(() => setQuickFolders([]));
    }
    return () => {
      unsubscribeProjects();
      unsubscribeClients();
      unsubscribeTrash();
    };
  }, []);

  const loadDir = async (path: string, pushHistory = false) => {
    setLoadingDir(true);
    setSelectedPath(null);
    setViewerIndex(null);
    if (pushHistory && dirPath) {
      setHistory((h) => [...h, dirPath]);
    }
    setDirPath(path);
    try {
      const list = await listDirectoryEntriesNative(path);
      setEntries(list);
    } catch (e) {
      setEntries([]);
      store.toast('Could not open folder: ' + (e instanceof Error ? e.message : String(e)), 'error');
    } finally {
      setLoadingDir(false);
    }
  };

  const openRecent = async (id: string) => {
    const p = await loadProject(id);
    if (!p) return store.toast('Project not found', 'error');
    // A backup newer than the saved copy means the last session ended before its final save: restore it,
    // and offer to go back to the saved version.
    const auto = await latestAutosave(id);
    if (auto && auto.t > p.modified + 1000) {
      store.loadProject(auto.p);
      store.set({ dirty: true });
      store.toast('Restored changes from your last session', 'info', { label: 'Use saved version', run: () => store.loadProject(p) });
    } else {
      store.loadProject(p);
    }
  };

  const openDiskProject = async (path: string) => {
    try {
      const text = await readProjectFileNative(path);
      const proj = parseProjectText(text);
      store.loadProject(proj);
      store.toast(`Opened ${baseName(path)}`, 'success');
    } catch (e) {
      store.toast('Could not open file: ' + (e instanceof Error ? e.message : String(e)), 'error');
    }
  };

  const openDroppedFiles = async (files: FileList) => {
    const f = [...files].find((x) => PROJECT_FILE.test(x.name));
    if (!f) {
      store.toast('Drop a Landscape Logics project file (.landscapelogics or .landscapelogics.json)', 'error');
      return;
    }
    try {
      const proj = parseProjectText(await f.text());
      await openAndKeep(proj);
      store.toast(`Opened "${proj.name}" — it's now in your projects`, 'success');
    } catch (e) {
      store.toast(`Couldn't open ${f.name}: ${e instanceof Error ? e.message : String(e)}`, 'error');
    }
  };

  const selectFolder = (f: QuickFolder) => {
    setActiveNav(f.id);
    setHistory([]);
    setQuery('');
    void loadDir(f.path, false);
  };

  const goBack = () => {
    if (!history.length) return;
    const prev = history[history.length - 1];
    setHistory((h) => h.slice(0, -1));
    void loadDir(prev, false);
  };

  const goUp = () => {
    if (!dirPath) return;
    const par = parentDir(dirPath);
    if (par && par !== dirPath) void loadDir(par, true);
  };

  const q = query.trim().toLowerCase();

  const filteredEntries = useMemo(
    () => entries.filter((e) => !q || e.name.toLowerCase().includes(q)),
    [entries, q],
  );

  const fileRows = useMemo(() => filteredEntries.filter((e) => !e.is_image), [filteredEntries]);
  const images = useMemo(() => filteredEntries.filter((e) => e.is_image), [filteredEntries]);
  const openImage = (path: string) => {
    const i = images.findIndex((im) => im.path === path);
    if (i >= 0) setViewerIndex(i);
  };

  const selectedEntry = useMemo(
    () => entries.find((e) => e.path === selectedPath) ?? null,
    [entries, selectedPath],
  );

  const activeFolderMeta = quickFolders.find((f) => f.id === activeNav);
  const navTitle = activeNav === 'clients' ? 'Clients' : activeNav === 'leads' ? 'Leads' : activeNav === 'field-visits' ? 'Field visits' : activeNav === 'trash' ? 'Trash' : 'Projects';

  return (
    <div
      className={cx('home-shell', dragging && 'dropping')}
      onDragEnter={(e) => {
        if (!e.dataTransfer.types.includes('Files')) return;
        e.preventDefault();
        dragDepth.current++;
        setDragging(true);
      }}
      onDragOver={(e) => {
        if (e.dataTransfer.types.includes('Files')) e.preventDefault();
      }}
      onDragLeave={() => {
        dragDepth.current = Math.max(0, dragDepth.current - 1);
        if (!dragDepth.current) setDragging(false);
      }}
      onDrop={(e) => {
        if (!e.dataTransfer.files.length) return;
        e.preventDefault();
        dragDepth.current = 0;
        setDragging(false);
        void openDroppedFiles(e.dataTransfer.files);
      }}
    >
      {dragging && (
        <div className="drop-overlay">
          <Upload size={28} />
          <div>Drop a Landscape Logics project file (.landscapelogics or .landscapelogics.json) to open it</div>
        </div>
      )}
      {/* Left sidebar */}
      <aside className="home-side">
        <div className="home-brand">
          <BrandMark size={32} />
          <div>
            <div className="home-brand-title">Landscape Logics</div>
            <div className="home-brand-sub">Landscape Studio</div>
          </div>
        </div>

        <button
          type="button"
          className={cx('home-nav-item', activeNav === 'recents' && 'active')}
          aria-current={activeNav === 'recents' ? 'page' : undefined}
          onClick={() => {
            setActiveNav('recents');
            setDirPath(null);
            setSelectedPath(null);
            setQuery('');
          }}
        >
          {activeNav === 'recents' && <SpringPill layoutId="home-nav-pill" variant="soft" className="home-nav-pill" />}
          <LayoutGrid size={15} />
          <span className="grow" style={{ textAlign: 'left' }}>Projects</span>
          {recents.length > 0 && <span className="nav-count">{recents.length}</span>}
        </button>

        {estimates && (
        <button
          type="button"
          className={cx('home-nav-item', activeNav === 'clients' && 'active')}
          aria-current={activeNav === 'clients' ? 'page' : undefined}
          onClick={() => {
            setActiveNav('clients');
            setDirPath(null);
            setSelectedPath(null);
            setQuery('');
          }}
        >
          {activeNav === 'clients' && <SpringPill layoutId="home-nav-pill" variant="soft" className="home-nav-pill" />}
          <Users size={15} />
          <span className="grow" style={{ textAlign: 'left' }}>Clients</span>
          {clients.length > 0 && <span className="nav-count">{clients.length}</span>}
        </button>
        )}

        {estimates && leadsInbox && (
          <button
            type="button"
            className={cx('home-nav-item', activeNav === 'leads' && 'active')}
            aria-current={activeNav === 'leads' ? 'page' : undefined}
            onClick={() => {
              setActiveNav('leads');
              setDirPath(null);
              setSelectedPath(null);
              setQuery('');
            }}
          >
            {activeNav === 'leads' && <SpringPill layoutId="home-nav-pill" variant="soft" className="home-nav-pill" />}
            <Inbox size={15} />
            <span className="grow" style={{ textAlign: 'left' }}>Leads</span>
            {newLeads > 0 && <span className="nav-count unread" title={`${newLeads} unread`}>{newLeads}</span>}
          </button>
        )}

        {fieldVisitsOn && fieldInbox && (
          <button
            type="button"
            className={cx('home-nav-item', activeNav === 'field-visits' && 'active')}
            aria-current={activeNav === 'field-visits' ? 'page' : undefined}
            onClick={() => {
              setActiveNav('field-visits');
              setDirPath(null);
              setSelectedPath(null);
              setQuery('');
            }}
          >
            {activeNav === 'field-visits' && <SpringPill layoutId="home-nav-pill" variant="soft" className="home-nav-pill" />}
            <Smartphone size={15} />
            <span className="grow" style={{ textAlign: 'left' }}>Field visits</span>
            {newVisits > 0 && <span className="nav-count unread" title={`${newVisits} new from Field`}>{newVisits}</span>}
          </button>
        )}

        <button
          type="button"
          className={cx('home-nav-item', activeNav === 'trash' && 'active')}
          aria-current={activeNav === 'trash' ? 'page' : undefined}
          onClick={() => {
            setActiveNav('trash');
            setDirPath(null);
            setSelectedPath(null);
            setQuery('');
          }}
        >
          {activeNav === 'trash' && <SpringPill layoutId="home-nav-pill" variant="soft" className="home-nav-pill" />}
          <Trash2 size={15} />
          <span className="grow" style={{ textAlign: 'left' }}>Trash</span>
          {trashCount > 0 && <span className="nav-count">{trashCount}</span>}
        </button>

        {quickFolders.length > 0 && (
          <>
            <div className="home-side-group">Locations</div>
            {quickFolders.map((f) => (
              <button
                type="button"
                key={f.id}
                className={cx('home-nav-item', activeNav === f.id && 'active')}
                aria-current={activeNav === f.id ? 'page' : undefined}
                onClick={() => selectFolder(f)}
                title={f.path}
              >
                {activeNav === f.id && <SpringPill layoutId="home-nav-pill" variant="soft" className="home-nav-pill" />}
                {folderIcon(f.id)}
                <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{f.name}</span>
              </button>
            ))}
          </>
        )}

        <div className="home-side-foot">
          {AccountChip && <AccountChip />}
          <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
            {!mobile && assistants && <AssistantsButton dark align="left" dropUp />}
            <IconButton label="Settings" onClick={() => store.set({ dialog: { kind: 'config' } })}>
              <Settings size={15} />
            </IconButton>
          </div>
        </div>
      </aside>

      {/* Main browser pane */}
      <main className="home-main">
        <header className="home-topbar">
          {dirPath && (
            <>
              <IconButton label="Back" disabled={!history.length} onClick={goBack}>
                <ChevronLeft size={16} />
              </IconButton>
              <IconButton label="Parent folder" onClick={goUp}>
                <ArrowUp size={15} />
              </IconButton>
            </>
          )}
          <div className="home-crumb" title={dirPath ?? navTitle}>
            {activeNav === 'recents' ? (
              <LayoutGrid size={14} color="var(--accent-bright)" />
            ) : activeNav === 'clients' ? (
              <Users size={14} color="var(--accent-bright)" />
            ) : activeNav === 'leads' ? (
              <Inbox size={14} color="var(--accent-bright)" />
            ) : activeNav === 'field-visits' ? (
              <Smartphone size={14} color="var(--accent-bright)" />
            ) : activeNav === 'trash' ? (
              <Trash2 size={14} color="var(--accent-bright)" />
            ) : (
              <FolderOpen size={14} color="var(--accent-bright)" />
            )}
            <span>{dirPath ? baseName(dirPath) : navTitle}</span>
          </div>
          {dirPath && (
            <>
              <IconButton label="Refresh folder" onClick={() => void loadDir(dirPath, false)}>
                <RefreshCw size={14} />
              </IconButton>
              <IconButton label="Show in Explorer" onClick={() => void openInExplorerNative(dirPath)}>
                <ExternalLink size={14} />
              </IconButton>
            </>
          )}
          <div className="grow" />
          <SearchInput
            className="home-search-modern"
            ariaLabel={dirPath ? 'Filter folder' : `Search ${navTitle.toLowerCase()}`}
            placeholder={dirPath ? 'Filter folder…' : activeNav === 'clients' ? 'Search clients…' : activeNav === 'leads' ? 'Search leads…' : activeNav === 'field-visits' ? 'Search visits…' : activeNav === 'trash' ? 'Search the Trash…' : 'Search projects, clients, addresses…'}
            value={query}
            onChange={setQuery}
          />
        </header>

        <div className="home-content">
          <ViewTransition viewKey={activeNav}>
          {activeNav === 'recents' && !loaded ? (
            <ProjectGridSkeleton cards={6} showKpis={estimates} />
          ) : activeNav === 'recents' && recents.length === 0 ? (
            <Welcome />
          ) : activeNav === 'recents' ? (
            <>
              <div className="home-action-strip" role="toolbar" aria-label="Create or open a project">
                {!mobile && (
                  <button className="btn btn-primary" onClick={newProjectFlow}>
                    <FilePlus2 size={15} /> New project
                  </button>
                )}
                {capture && (
                  <button
                    className="btn"
                    onClick={() => store.set({ dialog: { kind: 'property-capture' } })}
                    title="Pull in aerials, house outline, terrain and Street View from an address"
                  >
                    <Camera size={15} /> Start from an address
                  </button>
                )}
                {fieldVisitsOn && edition.fieldApp && (
                  <a className="btn" href={edition.fieldApp.url} title="Map and document a site visit">
                    <Smartphone size={15} /> Field Visits
                  </a>
                )}
                <button
                  className="btn"
                  onClick={() => store.loadProject(buildDemoProject(), { notSaved: true })}
                  title="Open the built-in finished backyard sample"
                >
                  <Sparkles size={15} /> Explore the sample
                </button>
                <button
                  className="btn btn-ghost"
                  onClick={importFlow}
                  title="Open a .landscapelogics or .landscapelogics.json file (or drop one anywhere on this page)"
                >
                  <Upload size={15} /> Open a file
                </button>
              </div>

              <div className="home-section-label">
                <Clock size={12} /> Your projects
              </div>
              <PipelineView
                pipeline={estimates}
                projects={recents}
                clients={clients}
                query={query}
                onOpen={(id) => void openRecent(id)}
                onRefresh={refreshAll}
                unread={fieldInbox?.unreadProjects}
              />
            </>
          ) : activeNav === 'leads' ? (
            leadsInbox?.render({ clients, query, onRefresh: refreshAll, onOpenClients: () => { setActiveNav('clients'); setQuery(''); } })
          ) : activeNav === 'field-visits' ? (
            fieldInbox?.render({ projects: recents, query, onOpenProject: (id) => void openRecent(id), onRefresh: refreshAll })
          ) : activeNav === 'trash' ? (
            <TrashView query={query} onRestored={refreshAll} />
          ) : activeNav === 'clients' ? (
            <ClientDirectory
              clients={clients}
              projects={recents}
              query={query}
              onOpenProject={(id) => void openRecent(id)}
              onRefresh={refreshAll}
            />
          ) : (
            <>
              <div className="home-section-label">
                <Folder size={12} /> {activeFolderMeta?.name ?? 'Folder'} · {dirPath}
              </div>
              {loadingDir ? (
                <EmptyState icon={<RefreshCw size={18} className="spin" />} title="Loading folder…" />
              ) : filteredEntries.length === 0 ? (
                <EmptyState
                  icon={<FolderOpen size={18} />}
                  title="Nothing here yet"
                  text="No subfolders, pictures, or Landscape Logics project files (.landscapelogics, .landscapelogics.json) were found in this folder."
                />
              ) : (
                <>
                <div className="file-list">
                  {fileRows.map((entry) => {
                    const sel = selectedPath === entry.path;
                    return (
                      <div
                        key={entry.path}
                        className={cx('file-row interactive-row', sel && 'selected')}
                        onClick={() => setSelectedPath(entry.path)}
                        onDoubleClick={() => {
                          if (entry.is_dir) void loadDir(entry.path, true);
                          else void openDiskProject(entry.path);
                        }}
                      >
                        {entry.is_dir && entry.preview ? (
                          <Thumb path={entry.preview} className="folder-thumb" alt={entry.name} />
                        ) : entry.is_dir ? (
                          <Folder size={17} color={entry.is_capture ? 'var(--accent-bright)' : 'var(--blue)'} />
                        ) : (
                          <svg width="22" height="24" viewBox="0 0 24 26" style={{ flex: 'none' }} aria-hidden="true">
                            <path d="M4 1.5h11.5L20.5 6.5V22.5a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V3.5a2 2 0 0 1 2-2Z" fill="#f7f8f4" stroke="#9db0a0" strokeWidth="1.2" />
                            <path d="M15.5 1.5V5.5a1 1 0 0 0 1 1h4" fill="#dfe9e0" stroke="#9db0a0" strokeWidth="1.1" strokeLinejoin="round" />
                            <rect x="4.5" y="8" width="13.5" height="10.5" rx="2" fill="#9bcce0" />
                            <circle cx="14.5" cy="11" r="1.7" fill="#fef3ce" />
                            <path d="M4.5 14.5 Q8.5 11.5 12.5 14 T18 13.5 L18 18.5 L4.5 18.5 Z" fill="#639d53" />
                            <path d="M4.5 16.3 Q9.5 14.5 14 16.5 T18 15.8 L18 18.5 L4.5 18.5 Z" fill="#295930" />
                            <rect x="5" y="20.2" width="12.5" height="2.4" rx="1.2" fill="#1d3b2e" />
                          </svg>
                        )}
                        <span className="file-row-name">{entry.name}</span>
                        {entry.is_capture && <span className="file-badge">Property Capture</span>}
                        {!entry.is_dir && <span className="file-row-meta">{fmtBytes(entry.size)}</span>}
                        <span className="file-row-meta" style={{ width: 92, textAlign: 'right' }}>
                          {fmtDate(entry.modified_ms)}
                        </span>
                        {entry.is_dir ? (
                          <IconButton
                            label="Open folder"
                            onClick={(e) => {
                              e.stopPropagation();
                              void loadDir(entry.path, true);
                            }}
                          >
                            <ChevronRight size={15} />
                          </IconButton>
                        ) : (
                          <button
                            className="btn btn-sm"
                            onClick={(e) => {
                              e.stopPropagation();
                              void openDiskProject(entry.path);
                            }}
                          >
                            Open
                          </button>
                        )}
                      </div>
                    );
                  })}
                </div>
                {images.length > 0 && (
                  <>
                    <div className="home-section-label" style={{ marginTop: fileRows.length ? 18 : 0 }}>
                      <ImageIcon size={12} /> Pictures · {images.length}
                    </div>
                    <ImageGrid images={images} selectedPath={selectedPath} onSelect={setSelectedPath} onOpen={setViewerIndex} />
                  </>
                )}
                </>
              )}
            </>
          )}
          </ViewTransition>
        </div>
        {viewerIndex !== null && images[viewerIndex] && (
          <ImageViewer images={images} index={viewerIndex} onIndex={setViewerIndex} onClose={() => setViewerIndex(null)} />
        )}

        {/* Bottom action bar matching Mac Open dialog (desktop folder browsing only; the web has no folders) */}
        {quickFolders.length > 0 && (
        <footer className="home-foot">
          <button className="btn btn-primary" onClick={newProjectFlow}>
            <FilePlus2 size={14} /> New Document
          </button>
          {capture && (
            <button className="btn" onClick={() => store.set({ dialog: { kind: 'property-capture' } })}>
              <Camera size={14} /> Capture Property…
            </button>
          )}
          <div className="grow" />
          <button
            className="btn"
            onClick={() => {
              if (selectedEntry?.is_image) openImage(selectedEntry.path);
              else if (selectedEntry && !selectedEntry.is_dir) void openDiskProject(selectedEntry.path);
              else if (selectedEntry && selectedEntry.is_dir) void loadDir(selectedEntry.path, true);
              else void importFlow();
            }}
          >
            <FolderOpen size={14} />
            {selectedEntry
              ? selectedEntry.is_image
                ? 'View Picture'
                : selectedEntry.is_dir
                ? 'Open Folder'
                : 'Open Selected'
              : 'Browse Files…'}
          </button>
        </footer>
        )}
      </main>
    </div>
  );
}
