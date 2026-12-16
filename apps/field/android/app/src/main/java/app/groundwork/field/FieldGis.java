package app.groundwork.field;

import org.json.*;
import java.io.*;
import java.net.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.regex.*;
import static app.groundwork.field.FieldData.*;

final class FieldGis {
    static final String MONROE_PARCELS_URL =
            "https://services1.arcgis.com/yisUfwZZ4fyubK3R/arcgis/rest/services/Monroe_County_Parcels/FeatureServer/0";
    static final String NYS_ORTHO_URL =
            "https://orthos.its.ny.gov/arcgis/rest/services/wms/2023/MapServer";
    static final String NYS_ADDRESS_URL =
            "https://nysgeohub.ny.gov/arcgis/rest/services/Geocoder/NYS_Geocoder/GeocodeServer";
    static final String USA_STRUCTURES_URL =
            "https://services2.arcgis.com/FiaPA4ga0iQKduv3/arcgis/rest/services/USA_Structures_View/FeatureServer/0";
    static final String USGS_3DEP_URL =
            "https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer/exportImage";
    static final String ESRI_TILE_URL =
            "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/%d/%d/%d";
    static final String NYS_CREDIT = "NYS ITS Geospatial Services · 2023 orthoimagery";
    private static final String PARCEL_FIELDS =
            "OBJECTID,COUNTYSBL,PRINTKEY,PARCELADDRESS,PARCELADDRESSNUMBER,ACRES,YEARBUILT,NUMBEROFSTORIES";
    private static final String USA_FIELDS =
            "PROP_ADDR,PROP_CITY,PROP_ST,PROP_ZIP,SQMETERS,HEIGHT,OCC_CLS,PRIM_OCC,COUNTY,STATE";
    private static final Pattern COORD_PATTERN =
            Pattern.compile("^([+-]?(?:\\d+(?:\\.\\d*)?|\\.\\d+))(?:\\s*,\\s*|\\s+)([+-]?(?:\\d+(?:\\.\\d*)?|\\.\\d+))$");
    private static final String ADDRESS_BIAS = "-77.61,43.15"; // Rochester, NY
    private static final Set<String> PROPERTY_TYPES = new HashSet<>(Arrays.asList(
            "PointAddress", "Subaddress", "StreetAddress", "StreetInt"));

    interface Progress { void onStatus(String message); }

    static boolean canSuggestAddresses(String query) {
        return query.length() >= 5 && query.codePoints().anyMatch(Character::isLetter);
    }

    static JSONArray coordinates(String query) throws IOException {
        Matcher match = COORD_PATTERN.matcher(query);
        if (!match.matches()) return null;
        double lat = Double.parseDouble(match.group(1));
        double lon = Double.parseDouble(match.group(2));
        if (Math.abs(lat) > 90 || Math.abs(lon) > 180) {
            throw new IOException("Enter latitude between −90 and 90 and longitude between −180 and 180.");
        }
        return point(lon, lat);
    }

    static List<JSONObject> addressSuggestions(String query) throws IOException, JSONException {
        JSONObject body = addressResponse("suggest", "text=" + enc(query)
                + "&maxSuggestions=5&returnCollections=false");
        JSONArray suggestions = body.getJSONArray("suggestions");
        List<JSONObject> results = new ArrayList<>();
        Set<String> labels = new HashSet<>();
        for (int i = 0; i < suggestions.length(); i++) {
            JSONObject suggestion = suggestions.optJSONObject(i);
            if (suggestion == null || suggestion.optBoolean("isCollection")) continue;
            String label = suggestion.optString("text");
            String key = suggestion.optString("magicKey");
            if (!label.isEmpty() && !key.isEmpty() && labels.add(label)) {
                results.add(obj("label", label, "magicKey", key));
            }
        }
        return results;
    }

    static List<JSONObject> addressSearch(String query, String magicKey) throws IOException, JSONException {
        String params = "SingleLine=" + enc(query) + "&outSR=4326&outFields=Addr_type&matchOutOfRange=false";
        params += magicKey == null ? "&maxLocations=6" : "&maxLocations=1&magicKey=" + enc(magicKey);
        JSONArray candidates = addressResponse("findAddressCandidates", params).getJSONArray("candidates");
        List<JSONObject> results = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        for (int i = 0; i < candidates.length(); i++) {
            JSONObject candidate = candidates.optJSONObject(i);
            if (candidate == null || candidate.optDouble("score", 0) < 80) continue;
            JSONObject attributes = candidate.optJSONObject("attributes");
            if (attributes == null || !PROPERTY_TYPES.contains(attributes.optString("Addr_type"))) continue;
            JSONObject location = candidate.optJSONObject("location");
            String label = candidate.optString("address");
            if (location == null || label.isEmpty()) continue;
            double lon = location.optDouble("x");
            double lat = location.optDouble("y");
            if (!Double.isFinite(lon) || !Double.isFinite(lat)) continue;
            JSONArray pt = point(lon, lat);
            if (valid(pt) && seen.add(label + "|" + pt)) results.add(obj("label", label, "point", pt));
        }
        return results;
    }

    private static JSONObject addressResponse(String operation, String params) throws IOException, JSONException {
        String url = NYS_ADDRESS_URL + "/" + operation + "?" + params
                + "&location=" + enc(ADDRESS_BIAS) + "&category=Address&f=json";
        JSONObject body = new JSONObject(httpText(url, 10_000));
        if (body.has("error")) throw new IOException("The NYS address service returned an error.");
        return body;
    }

    static List<JSONObject> parcelsAt(double lon, double lat) throws IOException, JSONException {
        String url = MONROE_PARCELS_URL + "/query?outFields=" + enc(PARCEL_FIELDS)
                + "&returnGeometry=true&outSR=4326&f=json"
                + "&geometry=" + enc(lon + "," + lat)
                + "&geometryType=esriGeometryPoint&inSR=4326&spatialRel=esriSpatialRelIntersects&where=1%3D1";
        JSONObject body = new JSONObject(httpText(url, 15_000));
        if (body.has("error")) throw new IOException("Monroe County parcel service returned an error.");
        JSONArray features = body.optJSONArray("features");
        List<JSONObject> parcels = new ArrayList<>();
        if (features == null) return parcels;
        for (int i = 0; i < features.length(); i++) {
            JSONObject f = features.optJSONObject(i);
            if (f == null) continue;
            JSONObject attrs = f.optJSONObject("attributes");
            JSONObject geom = f.optJSONObject("geometry");
            JSONArray rawRings = geom == null ? null : geom.optJSONArray("rings");
            if (attrs == null || rawRings == null) continue;
            JSONArray rings = arr();
            for (int r = 0; r < rawRings.length(); r++) {
                JSONArray ring = rawRings.optJSONArray(r);
                if (ring != null && ring.length() >= 4) {
                    boolean allOk = true;
                    for (int k = 0; k < ring.length(); k++) {
                        if (!valid(ring.optJSONArray(k))) { allOk = false; break; }
                    }
                    if (allOk) rings.put(ring);
                }
            }
            if (rings.length() == 0) continue;
            JSONArray outer = rings.optJSONArray(0);
            JSONArray outlineLatLon = arr();
            for (int k = 0; k < outer.length(); k++) {
                JSONArray pt = outer.optJSONArray(k);
                outlineLatLon.put(arr(lat(pt), lon(pt)));
            }
            String addr = cleanAttr(attrs, "PARCELADDRESS");
            String num = cleanAttr(attrs, "PARCELADDRESSNUMBER");
            if (addr != null && num != null && !addr.startsWith(num)) addr = num + " " + addr;
            String sbl = cleanAttr(attrs, "COUNTYSBL");
            String printKey = cleanAttr(attrs, "PRINTKEY");
            String oid = cleanAttr(attrs, "OBJECTID");
            String parcelId = printKey != null ? printKey : (sbl != null ? sbl : oid);
            String id = sbl != null ? sbl : parcelId;
            if (id == null) continue;
            JSONObject record = obj(
                    "outline", outlineLatLon,
                    "source", "Monroe County, NY tax parcels",
                    "serviceURL", MONROE_PARCELS_URL
            );
            if (addr != null) set(record, "address", addr);
            if (parcelId != null) set(record, "parcelID", parcelId);
            putPositiveDouble(record, "acres", attrs, "ACRES");
            putPositiveInt(record, "yearBuilt", attrs, "YEARBUILT");
            putPositiveDouble(record, "stories", attrs, "NUMBEROFSTORIES");
            parcels.add(obj("id", id, "record", record, "rings", rings));
        }
        return parcels;
    }

    static JSONObject downloadPack(FieldData data, JSONObject visit, JSONObject previous, Progress progress) throws IOException {
        String visitId = visit.optString("id");
        JSONArray b = bounds(visit);
        double w = b.optDouble(0), s = b.optDouble(1), e = b.optDouble(2), n = b.optDouble(3);
        JSONArray center = point((w + e) / 2.0, (s + n) / 2.0);
        JSONArray xy = local(point(w, s), point(e, n));
        double widthM = Math.max(1.0, lon(xy)), heightM = Math.max(1.0, lat(xy));
        double span = Math.max(widthM, heightM) + 3.0;
        double dLat = span / 2.0 / 111320.0;
        double dLon = dLat / Math.cos(Math.toRadians(lat(center)));
        int gridSize = Math.min(361, (int) Math.ceil(span) + 1);

        // Keep the saved imagery while it still covers the visit. If the parcel changed and it no longer does,
        // download it again rather than keep tiles that fall outside the new visit area.
        FieldPackBounds.Reuse reuse = FieldPackBounds.reusable(previous == null ? null : previous.optJSONArray("tiles"), b);
        JSONArray tiles = reuse.covers ? reuse.tiles : null;
        if (tiles == null) {
            if (progress != null) progress.onStatus("Downloading NYS 2023 orthoimagery…");
            try {
                tiles = fetchNysTiles(data, visitId, w, s, e, n, widthM, heightM);
            } catch (Exception ignored) {
                tiles = arr();
            }
        }

        JSONObject terrain = previous != null ? previous.optJSONObject("terrain") : null;
        if (terrain == null) {
            if (progress != null) progress.onStatus("Downloading USGS 3DEP terrain…");
            try {
                float[] dem = fetch3DEP(lat(center), lon(center), span, gridSize);
                if (dem != null) {
                    JSONArray values = arr();
                    for (float v : dem) values.put((double) v);
                    terrain = obj(
                            "bounds", arr(lon(center) - dLon, lat(center) - dLat, lon(center) + dLon, lat(center) + dLat),
                            "size", gridSize,
                            "values", values
                    );
                }
            } catch (Exception ignored) {}
        }

        JSONArray buildings = previous != null ? previous.optJSONArray("buildings") : null;
        if (buildings == null) {
            if (progress != null) progress.onStatus("Downloading building outlines…");
            try {
                double radius = Math.hypot(widthM, heightM) / 2.0;
                buildings = fetchUSAStructures(lat(center), lon(center), radius);
                if (buildings.length() == 0) {
                    try { buildings = fetchOsmBuildings(lat(center), lon(center), radius); }
                    catch (Exception ignored) {}
                }
            } catch (Exception ignored) {
                try {
                    buildings = fetchOsmBuildings(lat(center), lon(center), Math.hypot(widthM, heightM) / 2.0);
                } catch (Exception ignored2) {
                    buildings = null;
                }
            }
        }

        JSONObject pack = obj(
                // NYS returns each tile's extent stretched north/south, so the pack covers the visit and every tile.
                "bounds", FieldPackBounds.withTiles(b, tiles),
                "imagery", NYS_CREDIT,
                "tiles", tiles,
                "buildings", buildings,
                "terrain", terrain
        );
        if (tiles.length() > 0 && terrain != null && buildings != null && visit.optJSONObject("parcel") != null) {
            set(pack, "savedAt", System.currentTimeMillis());
        }
        return pack;
    }

    private static JSONArray fetchNysTiles(FieldData data, String visitId,
                                           double w, double s, double e, double n,
                                           double widthM, double heightM) throws IOException, JSONException {
        int cols = Math.min(4, Math.max(1, (int) Math.ceil(widthM / 115.0)));
        int rows = Math.min(4, Math.max(1, (int) Math.ceil(heightM / 115.0)));
        JSONArray result = arr();
        for (int i = 0; i < rows * cols; i++) {
            int col = i % cols, row = i / cols;
            double tw = w + (double) col / cols * (e - w);
            double ts = s + (double) row / rows * (n - s);
            double te = w + (double) (col + 1) / cols * (e - w);
            double tn = s + (double) (row + 1) / rows * (n - s);
            int pxW = Math.min(768, Math.max(128, (int) Math.ceil((widthM / cols) / 0.30)));
            int pxH = Math.min(768, Math.max(128, (int) Math.ceil((heightM / rows) / 0.30)));
            String base = NYS_ORTHO_URL + "/export?bbox=" + enc(tw + "," + ts + "," + te + "," + tn)
                    + "&bboxSR=4326&imageSR=4326&size=" + pxW + "," + pxH + "&format=png32&transparent=true";
            byte[] img = httpBytes(base + "&f=image", 30_000);
            JSONObject desc = new JSONObject(httpText(base + "&f=json", 20_000));
            JSONObject ext = desc.optJSONObject("extent");
            JSONArray tileBounds = ext == null ? null
                    : arr(ext.opt("xmin"), ext.opt("ymin"), ext.opt("xmax"), ext.opt("ymax"));
            if (!FieldPackBounds.valid(tileBounds)) throw new IOException("NYS imagery has no usable map extent.");
            String rel = "maps/nys-" + i + ".png";
            File file = data.media(visitId, rel);
            try (FileOutputStream fos = new FileOutputStream(file)) {
                fos.write(img);
            }
            result.put(obj(
                    "id", "nys-" + i,
                    "file", rel,
                    "bounds", tileBounds
            ));
        }
        return result;
    }

    static float[] fetch3DEP(double lat, double lon, double sizeM, int n) throws IOException {
        double dLat = sizeM / 2.0 / 111320.0;
        double dLon = sizeM / 2.0 / (111320.0 * Math.cos(Math.toRadians(lat)));
        String url = USGS_3DEP_URL + "?bbox=" + enc((lon - dLon) + "," + (lat - dLat) + "," + (lon + dLon) + "," + (lat + dLat))
                + "&bboxSR=4326&imageSR=4326&size=" + n + "," + n
                + "&format=tiff&pixelType=F32&noData=-9999&interpolation=RSP_BilinearInterpolation&f=image";
        byte[] bytes = httpBytes(url, 30_000);
        return parseFloatTiffSouthFirst(bytes, n, n);
    }

    static float[] parseFloatTiffSouthFirst(byte[] bytes, int expectW, int expectH) {
        if (bytes == null || bytes.length <= 8) return null;
        boolean le;
        if (bytes[0] == 0x49 && bytes[1] == 0x49) le = true;
        else if (bytes[0] == 0x4D && bytes[1] == 0x4D) le = false;
        else return null;
        ByteBuffer buf = ByteBuffer.wrap(bytes).order(le ? ByteOrder.LITTLE_ENDIAN : ByteOrder.BIG_ENDIAN);
        int ifd = buf.getInt(4);
        if (ifd <= 0 || ifd + 2 > bytes.length) return null;
        int count = buf.getShort(ifd) & 0xFFFF;
        int w = 0, h = 0, bits = 0, compression = 1, format = 1, tw = 0, th = 0, rowsPerStrip = 0;
        int[] offsets = new int[0], tileOffsets = new int[0];
        for (int k = 0; k < count; k++) {
            int e = ifd + 2 + k * 12;
            if (e + 12 > bytes.length) break;
            int tag = buf.getShort(e) & 0xFFFF;
            int type = buf.getShort(e + 2) & 0xFFFF;
            int cnt = buf.getInt(e + 4);
            int val = type == 3 ? (buf.getShort(e + 8) & 0xFFFF) : buf.getInt(e + 8);
            switch (tag) {
                case 256: w = val; break;
                case 257: h = val; break;
                case 258: bits = val; break;
                case 259: compression = val; break;
                case 273: offsets = readOffsetArray(buf, bytes.length, e, type, cnt); break;
                case 278: rowsPerStrip = val; break;
                case 322: tw = val; break;
                case 323: th = val; break;
                case 324: tileOffsets = readOffsetArray(buf, bytes.length, e, type, cnt); break;
                case 339: format = val; break;
                default: break;
            }
        }
        if (w <= 0 || h <= 0 || bits != 32 || compression != 1 || format != 3) return null;
        float[] raw = new float[w * h];
        if (tileOffsets.length > 0 && tw > 0 && th > 0) {
            int across = (w + tw - 1) / tw;
            for (int t = 0; t < tileOffsets.length; t++) {
                int off = tileOffsets[t];
                int tx = (t % across) * tw, ty = (t / across) * th;
                for (int r = 0; r < th; r++) {
                    if (ty + r >= h) continue;
                    for (int c = 0; c < tw; c++) {
                        if (tx + c >= w) continue;
                        int o = off + (r * tw + c) * 4;
                        if (o < 0 || o + 4 > bytes.length) return null;
                        raw[(ty + r) * w + tx + c] = buf.getFloat(o);
                    }
                }
            }
        } else if (offsets.length > 0) {
            int rps = rowsPerStrip > 0 ? rowsPerStrip : Math.max(1, h / offsets.length);
            int written = 0;
            for (int si = 0; si < offsets.length; si++) {
                int off = offsets[si];
                int rows = Math.min(rps, h - si * rps);
                int countPx = rows * w;
                for (int k = 0; k < countPx; k++) {
                    int o = off + k * 4;
                    if (o < 0 || o + 4 > bytes.length || written >= w * h) return null;
                    raw[written++] = buf.getFloat(o);
                }
            }
            if (written != w * h) return null;
        } else {
            return null;
        }
        // Flip rows so row 0 is south edge, replace noData (-9999) with mean of valid pixels
        float[] out = new float[w * h];
        double sum = 0;
        int validCount = 0;
        for (int r = 0; r < h; r++) {
            for (int c = 0; c < w; c++) {
                float v = raw[(h - 1 - r) * w + c];
                if (Float.isFinite(v) && v > -1000f && v < 10000f) {
                    sum += v;
                    validCount++;
                }
                out[r * w + c] = v;
            }
        }
        if (validCount == 0) return null;
        float fallback = (float) (sum / validCount);
        for (int i = 0; i < out.length; i++) {
            if (!Float.isFinite(out[i]) || out[i] <= -1000f || out[i] >= 10000f) out[i] = fallback;
        }
        return (w == expectW && h == expectH) ? out : out;
    }

    private static int[] readOffsetArray(ByteBuffer buf, int len, int entryOffset, int type, int cnt) {
        int[] out = new int[cnt];
        if (cnt == 1) {
            out[0] = type == 3 ? (buf.getShort(entryOffset + 8) & 0xFFFF) : buf.getInt(entryOffset + 8);
            return out;
        }
        int ptr = buf.getInt(entryOffset + 8);
        int stride = type == 3 ? 2 : 4;
        for (int i = 0; i < cnt; i++) {
            int o = ptr + i * stride;
            if (o < 0 || o + stride > len) return new int[0];
            out[i] = type == 3 ? (buf.getShort(o) & 0xFFFF) : buf.getInt(o);
        }
        return out;
    }

    private static JSONArray fetchUSAStructures(double lat, double lon, double radiusM) throws IOException, JSONException {
        double dLat = radiusM / 111320.0;
        double dLon = radiusM / (111320.0 * Math.cos(Math.toRadians(lat)));
        String env = (lon - dLon) + "," + (lat - dLat) + "," + (lon + dLon) + "," + (lat + dLat);
        String url = USA_STRUCTURES_URL + "/query?outFields=" + enc(USA_FIELDS)
                + "&returnGeometry=true&outSR=4326&f=json&geometry=" + enc(env)
                + "&geometryType=esriGeometryEnvelope&inSR=4326&spatialRel=esriSpatialRelIntersects&where=1%3D1";
        JSONObject body = new JSONObject(httpText(url, 20_000));
        JSONArray features = body.optJSONArray("features");
        JSONArray out = arr();
        if (features == null) return out;
        for (int i = 0; i < features.length(); i++) {
            JSONObject f = features.optJSONObject(i);
            if (f == null) continue;
            JSONObject attrs = f.optJSONObject("attributes");
            JSONObject geom = f.optJSONObject("geometry");
            JSONArray rings = geom == null ? null : geom.optJSONArray("rings");
            if (rings == null || rings.length() == 0) continue;
            JSONArray ring = rings.optJSONArray(0);
            if (ring == null || ring.length() < 3) continue;
            JSONArray outline = arr();
            double sumLat = 0, sumLon = 0;
            for (int k = 0; k < ring.length(); k++) {
                JSONArray pt = ring.optJSONArray(k);
                double pLon = pt.optDouble(0), pLat = pt.optDouble(1);
                outline.put(arr(pLat, pLon));
                sumLat += pLat;
                sumLon += pLon;
            }
            JSONObject rec = obj(
                    "lat", sumLat / ring.length(),
                    "lon", sumLon / ring.length(),
                    "outline", outline,
                    "source", "USA Structures"
            );
            if (attrs != null) {
                String addr = cleanAttr(attrs, "PROP_ADDR");
                if (addr != null) set(rec, "address", addr);
                putPositiveDouble(rec, "areaM2", attrs, "SQMETERS");
                putPositiveDouble(rec, "heightM", attrs, "HEIGHT");
            }
            out.put(rec);
        }
        return out;
    }

    private static JSONArray fetchOsmBuildings(double lat, double lon, double radiusM) throws IOException, JSONException {
        int r = Math.min(250, Math.max(40, (int) Math.round(radiusM)));
        String q = "[out:json][timeout:15];way[\"building\"](around:" + r + "," + lat + "," + lon + ");out body;>;out skel qt;";
        HttpURLConnection conn = (HttpURLConnection) new URL("https://overpass-api.de/api/interpreter").openConnection();
        conn.setRequestMethod("POST");
        conn.setConnectTimeout(15_000);
        conn.setReadTimeout(20_000);
        conn.setDoOutput(true);
        conn.setRequestProperty("Content-Type", "application/x-www-form-urlencoded");
        try (OutputStream os = conn.getOutputStream()) {
            os.write(("data=" + enc(q)).getBytes(StandardCharsets.UTF_8));
        }
        if (conn.getResponseCode() != 200) throw new IOException("Overpass HTTP " + conn.getResponseCode());
        JSONObject json = new JSONObject(readStreamText(conn.getInputStream()));
        JSONArray elements = json.optJSONArray("elements");
        Map<Long, double[]> nodes = new HashMap<>();
        JSONArray out = arr();
        if (elements == null) return out;
        for (int i = 0; i < elements.length(); i++) {
            JSONObject el = elements.optJSONObject(i);
            if (el != null && "node".equals(el.optString("type"))) {
                nodes.put(el.optLong("id"), new double[]{el.optDouble("lat"), el.optDouble("lon")});
            }
        }
        for (int i = 0; i < elements.length(); i++) {
            JSONObject el = elements.optJSONObject(i);
            if (el == null || !"way".equals(el.optString("type"))) continue;
            JSONArray nds = el.optJSONArray("nodes");
            if (nds == null || nds.length() < 3) continue;
            JSONArray outline = arr();
            double sumLat = 0, sumLon = 0;
            int cnt = 0;
            for (int k = 0; k < nds.length(); k++) {
                double[] ll = nodes.get(nds.optLong(k));
                if (ll != null) {
                    outline.put(arr(ll[0], ll[1]));
                    sumLat += ll[0];
                    sumLon += ll[1];
                    cnt++;
                }
            }
            if (cnt >= 3) {
                out.put(obj("lat", sumLat / cnt, "lon", sumLon / cnt, "outline", outline, "source", "OpenStreetMap"));
            }
        }
        return out;
    }

    static List<EsriTile> esriTiles(double west, double south, double east, double north) {
        int z = 19;
        double n = Math.pow(2, z);
        int left = (int) Math.floor((west + 180.0) / 360.0 * n);
        int right = (int) Math.floor((east + 180.0) / 360.0 * n);
        int top = (int) Math.floor(latTile(north, n));
        int bottom = (int) Math.floor(latTile(south, n));
        int cols = right - left + 1, rows = bottom - top + 1;
        List<EsriTile> list = new ArrayList<>();
        if (cols <= 0 || rows <= 0 || cols * rows > 48) return list;
        for (int r = 0; r < rows; r++) {
            for (int c = 0; c < cols; c++) {
                int x = left + c, y = top + r;
                double tw = x / n * 360.0 - 180.0;
                double te = (x + 1) / n * 360.0 - 180.0;
                double tn = tileLat(y, n);
                double ts = tileLat(y + 1, n);
                String url = String.format(Locale.US, ESRI_TILE_URL, z, y, x);
                list.add(new EsriTile("esri-" + x + "-" + y, tw, ts, te, tn, url));
            }
        }
        return list;
    }

    static final class EsriTile {
        final String id, url;
        final double west, south, east, north;
        EsriTile(String id, double west, double south, double east, double north, String url) {
            this.id = id; this.west = west; this.south = south; this.east = east; this.north = north; this.url = url;
        }
    }

    private static double latTile(double lat, double n) {
        double rad = Math.toRadians(lat);
        return (1.0 - Math.log(Math.tan(rad) + 1.0 / Math.cos(rad)) / Math.PI) / 2.0 * n;
    }

    private static double tileLat(double y, double n) {
        return Math.toDegrees(Math.atan(Math.sinh(Math.PI * (1.0 - 2.0 * y / n))));
    }

    private static String cleanAttr(JSONObject attrs, String key) {
        if (attrs == null || attrs.isNull(key)) return null;
        String v = attrs.optString(key, "").trim();
        return v.isEmpty() || "null".equalsIgnoreCase(v) ? null : v;
    }

    private static void putPositiveDouble(JSONObject dst, String key, JSONObject attrs, String srcKey) {
        double v = attrs.optDouble(srcKey, -1);
        if (Double.isFinite(v) && v > 0) set(dst, key, v);
    }

    private static void putPositiveInt(JSONObject dst, String key, JSONObject attrs, String srcKey) {
        int v = attrs.optInt(srcKey, -1);
        if (v > 0) set(dst, key, v);
    }

    static String enc(String s) {
        try { return URLEncoder.encode(s, "UTF-8"); }
        catch (UnsupportedEncodingException e) { return s; }
    }

    static String httpText(String urlStr, int timeoutMs) throws IOException {
        return new String(httpBytes(urlStr, timeoutMs), StandardCharsets.UTF_8);
    }

    static byte[] httpBytes(String urlStr, int timeoutMs) throws IOException {
        HttpURLConnection conn = (HttpURLConnection) new URL(urlStr).openConnection();
        conn.setConnectTimeout(timeoutMs);
        conn.setReadTimeout(timeoutMs);
        conn.setRequestProperty("User-Agent", "LandscapeLogicsField/0.2");
        int code = conn.getResponseCode();
        if (code != 200) throw new IOException("Service returned HTTP " + code);
        try (InputStream in = conn.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            copy(in, out);
            return out.toByteArray();
        } finally {
            conn.disconnect();
        }
    }

    private static String readStreamText(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (InputStream s = in) { copy(s, out); }
        return out.toString("UTF-8");
    }
}
