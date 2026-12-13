import type { PathPoint, Project } from '../model/types';

const EARTH_RADIUS_M = 6_378_137;

export interface Wgs84Point {
  lat: number;
  lng: number;
}

/** Convert plan meters (x east, y north before site.north is applied) to WGS84 near one site origin. */
export function localMetersToWgs84(
  lat: number,
  lon: number,
  point: Pick<PathPoint, 'x' | 'y'>,
  northDeg = 0,
): Wgs84Point | null {
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || !Number.isFinite(point.x) || !Number.isFinite(point.y)) return null;
  if (Math.abs(lat) >= 89.999) return null;
  const angle = (Number.isFinite(northDeg) ? northDeg : 0) * Math.PI / 180;
  const east = point.x * Math.cos(angle) - point.y * Math.sin(angle);
  const north = point.x * Math.sin(angle) + point.y * Math.cos(angle);
  const result = {
    lat: lat + (north / EARTH_RADIUS_M) * 180 / Math.PI,
    lng: lon + (east / (EARTH_RADIUS_M * Math.cos(lat * Math.PI / 180))) * 180 / Math.PI,
  };
  if (!Number.isFinite(result.lat) || !Number.isFinite(result.lng) || Math.abs(result.lat) > 90 || Math.abs(result.lng) > 180) return null;
  return result;
}

/** First visible closed property line, projected from the site's georeferenced origin. */
export function projectPropertyOutline(project: Project): Wgs84Point[] | null {
  if (project.site.lat === null || project.site.lon === null) return null;
  const line = project.objects.find((object) => object.type === 'propertyLine' && !object.hidden && object.closed && object.points.length >= 3);
  if (!line || line.type !== 'propertyLine') return null;
  const center = {
    x: project.site.x + project.site.width / 2,
    y: project.site.y + project.site.depth / 2,
  };
  const outline = line.points.map((point) => localMetersToWgs84(
    project.site.lat!,
    project.site.lon!,
    { x: point.x - center.x, y: point.y - center.y },
    project.site.north,
  ));
  return outline.every((point) => point !== null) ? outline as Wgs84Point[] : null;
}
