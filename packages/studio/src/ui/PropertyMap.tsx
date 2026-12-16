import { useEffect, useRef, useState } from 'react';
import { fetchMapsKey } from '../cloud/functions';
import type { Wgs84Point } from '../gis/propertyMap';
import { createMapsApiLoader, type MapHandle, type MapsApi, type Overlay } from '../gis/googleMapsLoader';

let loadMapsApi: (() => Promise<MapsApi>) | null = null;

function mapsApi(): Promise<MapsApi> {
  loadMapsApi ??= createMapsApiLoader({
    win: window,
    doc: {
      createScript: () => document.createElement('script'),
      appendScript: (script) => void document.head.appendChild(script as HTMLScriptElement),
    },
    fetchKey: () => fetchMapsKey('browser'),
  });
  return loadMapsApi();
}

export interface PropertyMapProps {
  lat: number | null;
  lon: number | null;
  outline?: Wgs84Point[] | null;
}

function messageFor(error: unknown): string {
  if (!navigator.onLine) return 'Google Maps is unavailable while you’re offline.';
  const raw = error instanceof Error ? error.message : String(error);
  if (/sign in/i.test(raw)) return 'Sign in with Google to load the property map.';
  if (/ApiNotActivated|key|permission|App Check/i.test(raw)) return 'Google Maps isn’t available for this account or app right now.';
  return 'Couldn’t load the Google satellite map. ' + raw;
}

/** Satellite map with one property point and, when present, the local property line projected to WGS84. */
export function PropertyMap({ lat, lon, outline }: PropertyMapProps) {
  const host = useRef<HTMLDivElement>(null);
  const [attempt, setAttempt] = useState(0);
  const [status, setStatus] = useState<'idle' | 'loading' | 'ready' | 'error'>('idle');
  const [error, setError] = useState('');
  const outlineKey = JSON.stringify(outline ?? []);
  const hasLocation = lat !== null && lon !== null && Number.isFinite(lat) && Number.isFinite(lon) && Math.abs(lat) <= 90 && Math.abs(lon) <= 180;

  useEffect(() => {
    if (!hasLocation) {
      setStatus('idle');
      setError('');
      return;
    }
    let active = true;
    let map: MapHandle | null = null;
    let marker: Overlay | null = null;
    let polygon: Overlay | null = null;
    let api: MapsApi | null = null;
    const loaded = (maps: MapsApi) => {
      if (!active || !host.current) return;
      api = maps;
      try {
        const center = { lat: lat!, lng: lon! };
        map = new maps.Map(host.current, {
          center,
          zoom: 19,
          mapTypeId: 'satellite',
          mapTypeControl: false,
          streetViewControl: false,
          fullscreenControl: false,
          rotateControl: false,
          tilt: 0,
          gestureHandling: 'cooperative',
        });
        marker = new maps.Marker({ map, position: center, title: 'Property location' });
        const points = JSON.parse(outlineKey) as Wgs84Point[];
        if (points.length >= 3) {
          polygon = new maps.Polygon({
            map,
            paths: points,
            strokeColor: '#a6cbb0',
            strokeWeight: 2,
            strokeOpacity: 1,
            fillColor: '#325e4a',
            fillOpacity: 0.2,
          });
          const bounds = new maps.LatLngBounds();
          points.forEach((point) => bounds.extend(point));
          map.fitBounds(bounds);
        }
        setStatus('ready');
        setError('');
      } catch (e) {
        failedMap(e);
      }
    };
    const failedMap = (e: unknown) => {
      if (!active) return;
      setStatus('error');
      setError(messageFor(e));
    };

    setStatus('loading');
    setError('');
    void (async () => {
      try {
        if (!window.google?.maps && !navigator.onLine) throw new Error('Offline');
        loaded(await mapsApi());
      } catch (e) {
        failedMap(e);
      }
    })();

    return () => {
      active = false;
      polygon?.setMap(null);
      marker?.setMap(null);
      if (map && api?.event) api.event.clearInstanceListeners(map);
      map = null;
      host.current?.replaceChildren();
    };
  }, [lat, lon, outlineKey, attempt]);

  if (!hasLocation) {
    return <div className="property-map-empty">Load a property location to show its satellite map.</div>;
  }
  return (
    <div className="property-map-wrap">
      <div ref={host} className="property-map" aria-label="Property satellite map" />
      {status === 'loading' && <div className="property-map-state">Loading satellite map…</div>}
      {status === 'error' && (
        <div className="property-map-state property-map-error" role="alert">
          <span>{error}</span>
          <button className="link-btn" onClick={() => setAttempt((n) => n + 1)}>Try again</button>
        </div>
      )}
    </div>
  );
}
