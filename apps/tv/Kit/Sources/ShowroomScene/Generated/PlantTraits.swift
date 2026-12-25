// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantTraits.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Visual traits derived from a plant definition: which leaf, flower and bark textures to use,
// fruit, habit hints. Port of src/plants/gen/traits.ts (genus table with form fallbacks).

import Foundation
import GroundworkCore

enum LeafKind: String {
    case broadleaf, lobed, narrow, round, compound, smallleaf, needle, conifer, scale, grass
    case palmFeather = "palm-feather", palmFan = "palm-fan", fern, bigleaf, banana, succulent
}
enum FlowerKind: String { case blossom, daisy, cluster, spike, ball, trumpet, plume }
enum BarkKind: String { case rough, smooth, birch, mottled, palmRing = "palm-ring", palmBoot = "palm-boot", fibrous }
enum ShellKind: String { case leaf, needle }
enum GrassHabit: String { case upright, arching, tuft, strap }
enum LeafStyle: String { case agave, aloe, strap, sword, cane, vase }

struct PalmTraits {
    var trunkR: Double
    var fronds: Int
    var droop: Double
    /// Number of trunks; negative means random 1...|n|.
    var trunks: Int
    var skirt = false
    var crownshaft: String? = nil
    var curve: Double? = nil
    var swollen = false
    var frondCell: Int? = nil
}

struct Traits {
    var leaf: LeafKind
    var leafCells: [Int]?
    var leafScale: Double
    var flower: FlowerKind
    var flowerCells: [Int]?
    var flowerScale: Double
    var flowerDensity: Double
    var bark: BarkKind
    var shell: ShellKind
    var fruit: String?
    var fruitSize: Double
    var fruitSeasons: [String]
    var spine: String?
    var marcescent: Bool
    var colorMix: Bool
    var hanging: Bool
    var grass: GrassHabit
    var palm: PalmTraits?
    var leafStyle: LeafStyle?
}

private typealias Patch = (inout Traits) -> Void

private func P(trunkR: Double, fronds: Int, droop: Double, trunks: Int, skirt: Bool = false, crownshaft: String? = nil, curve: Double? = nil, swollen: Bool = false, frondCell: Int? = nil) -> PalmTraits {
    PalmTraits(trunkR: trunkR, fronds: fronds, droop: droop, trunks: trunks, skirt: skirt, crownshaft: crownshaft, curve: curve, swollen: swollen, frondCell: frondCell)
}

// Ordered as in the web table; at lookup, shorter matching prefixes apply first.
private let GENUS: [(String, Patch)] = [
    // trees
    ("Acer", { $0.leaf = .lobed; $0.leafCells = [0, 1] }),
    ("Acer palmatum", { $0.leaf = .lobed; $0.leafCells = [0, 1]; $0.leafScale = 0.8; $0.bark = .smooth }),
    ("Acer griseum", { $0.leaf = .compound; $0.bark = .mottled }),
    ("Quercus", { $0.leaf = .lobed; $0.leafCells = [2, 3]; $0.marcescent = true }),
    ("Quercus virginiana", { $0.leaf = .broadleaf; $0.leafScale = 0.75; $0.marcescent = false }),
    ("Quercus agrifolia", { $0.leaf = .broadleaf; $0.leafScale = 0.75; $0.marcescent = false }),
    ("Quercus ilex", { $0.leaf = .broadleaf; $0.leafScale = 0.75; $0.marcescent = false }),
    ("Quercus phellos", { $0.leaf = .narrow; $0.leafScale = 0.8 }),
    ("Betula", { $0.leaf = .round; $0.leafScale = 0.8; $0.bark = .birch }),
    ("Ulmus", { $0.leaf = .broadleaf; $0.leafScale = 0.8 }),
    ("Ulmus parvifolia", { $0.leaf = .smallleaf; $0.bark = .mottled }),
    ("Zelkova", { $0.leaf = .broadleaf; $0.leafScale = 0.8 }),
    ("Ginkgo", { $0.leaf = .round }),
    ("Gleditsia", { $0.leaf = .compound }),
    ("Platanus", { $0.leaf = .lobed; $0.leafCells = [0, 1]; $0.leafScale = 1.2; $0.bark = .mottled }),
    ("Liriodendron", { $0.leaf = .round; $0.leafScale = 1.1 }),
    ("Liquidambar", { $0.leaf = .lobed; $0.leafCells = [0, 1] }),
    ("Tilia", { $0.leaf = .round }),
    ("Pistacia", { $0.leaf = .compound }),
    ("Salix", { $0.leaf = .narrow }),
    ("Prosopis", { $0.leaf = .compound; $0.leafScale = 0.8 }),
    ("Tipuana", { $0.leaf = .compound }),
    ("Bursera", { $0.leaf = .compound; $0.bark = .smooth }),
    ("Cercidiphyllum", { $0.leaf = .round; $0.leafScale = 0.8 }),
    ("Carpinus", { $0.leaf = .broadleaf; $0.bark = .smooth }),
    ("Fagus", { $0.leaf = .broadleaf; $0.bark = .smooth; $0.marcescent = true }),
    ("Cornus", { $0.leaf = .broadleaf; $0.flower = .blossom; $0.flowerCells = [3] }),
    ("Cornus sericea", { $0.flower = .cluster; $0.flowerCells = [3] }),
    ("Cercis", { $0.leaf = .round; $0.flower = .blossom; $0.flowerCells = [2]; $0.flowerDensity = 1.3 }),
    ("Lagerstroemia", { $0.leaf = .broadleaf; $0.leafScale = 0.75; $0.flower = .ball; $0.flowerCells = [1]; $0.bark = .mottled; $0.flowerDensity = 1.2 }),
    ("Magnolia", { $0.leaf = .broadleaf; $0.leafScale = 1.15; $0.flower = .trumpet; $0.flowerCells = [2]; $0.flowerScale = 1.3; $0.bark = .smooth }),
    ("Magnolia grandiflora", { $0.leafScale = 1.3; $0.flowerDensity = 0.6 }),
    ("Prunus", { $0.leaf = .broadleaf; $0.flower = .blossom; $0.flowerCells = [0, 1]; $0.flowerDensity = 1.3; $0.bark = .smooth }),
    ("Prunus laurocerasus", { $0.flower = .spike; $0.flowerCells = [1]; $0.flowerDensity = 0.6; $0.bark = .rough }),
    ("Prunus caroliniana", { $0.flower = .cluster; $0.flowerCells = [1]; $0.flowerDensity = 0.6; $0.bark = .rough }),
    ("Prunus persica", { $0.fruit = "#f0a060"; $0.fruitSize = 0.07 }),
    ("Prunus avium", { $0.fruit = "#7a1020"; $0.fruitSize = 0.03 }),
    ("Prunus salicina", { $0.fruit = "#5a1a40"; $0.fruitSize = 0.05 }),
    ("Amelanchier", { $0.leaf = .round; $0.leafScale = 0.8; $0.flower = .blossom; $0.flowerCells = [1]; $0.bark = .smooth }),
    ("Malus", { $0.leaf = .broadleaf; $0.flower = .blossom; $0.flowerCells = [0, 1]; $0.flowerDensity = 1.3 }),
    ("Malus domestica", { $0.fruit = "#c0262a"; $0.fruitSize = 0.08 }),
    ("Pyrus", { $0.leaf = .round; $0.flower = .blossom; $0.flowerCells = [0]; $0.fruit = "#c8c048"; $0.fruitSize = 0.08 }),
    ("Vitex", { $0.leaf = .narrow; $0.flower = .spike; $0.flowerCells = [1] }),
    ("Chilopsis", { $0.leaf = .narrow; $0.flower = .cluster; $0.flowerCells = [2] }),
    ("Parkinsonia", { $0.leaf = .compound; $0.leafScale = 0.7; $0.flower = .cluster; $0.flowerCells = [1]; $0.flowerDensity = 1.4; $0.bark = .smooth }),
    ("Jacaranda", { $0.leaf = .compound; $0.flower = .ball; $0.flowerCells = [1]; $0.flowerDensity = 1.3 }),
    ("Delonix", { $0.leaf = .compound; $0.flower = .blossom; $0.flowerCells = [1]; $0.flowerDensity = 1.3 }),
    ("Chionanthus", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [1] }),
    ("Syringa", { $0.leaf = .round; $0.flower = .ball; $0.flowerCells = [1] }),
    ("Syringa reticulata", { $0.leaf = .broadleaf; $0.bark = .smooth }),
    ("Koelreuteria", { $0.leaf = .compound; $0.flower = .ball; $0.flowerCells = [1] }),
    ("Crataegus", { $0.leaf = .broadleaf; $0.leafScale = 0.8; $0.flower = .blossom; $0.flowerCells = [0]; $0.fruit = "#c02020"; $0.fruitSize = 0.03; $0.fruitSeasons = ["fall", "winter"] }),
    ("Oxydendrum", { $0.leaf = .narrow; $0.flower = .spike; $0.flowerCells = [1] }),
    ("Olea", { $0.leaf = .narrow; $0.leafScale = 0.7 }),
    ("Corymbia", { $0.leaf = .narrow; $0.bark = .smooth }),
    ("Eucalyptus", { $0.leaf = .narrow; $0.bark = .smooth }),
    ("Arbutus", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [2]; $0.bark = .smooth; $0.fruit = "#d04a20"; $0.fruitSize = 0.025; $0.fruitSeasons = ["fall", "winter"] }),
    ("Laurus", { $0.leaf = .narrow }),
    ("Geijera", { $0.leaf = .narrow }),
    ("Schinus", { $0.leaf = .compound; $0.fruit = "#e0607a"; $0.fruitSize = 0.02; $0.fruitSeasons = ["fall", "winter"] }),
    ("Coccoloba", { $0.leaf = .round; $0.leafScale = 1.5 }),
    ("Dermatophyllum", { $0.leaf = .compound; $0.flower = .ball; $0.flowerCells = [1] }),
    ("Citrus", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 0.7; $0.fruit = "#f08a1a"; $0.fruitSize = 0.08; $0.fruitSeasons = ["fall", "winter", "spring"] }),
    ("Citrus meyeri", { $0.fruit = "#f2c230"; $0.fruitSize = 0.07 }),
    ("Eriobotrya", { $0.leaf = .broadleaf; $0.leafScale = 1.4; $0.flower = .ball; $0.flowerCells = [1]; $0.fruit = "#f0a830"; $0.fruitSize = 0.045; $0.fruitSeasons = ["spring"] }),
    ("Ficus carica", { $0.leaf = .lobed; $0.leafCells = [0, 1]; $0.leafScale = 1.3; $0.bark = .smooth; $0.fruit = "#5a3050"; $0.fruitSize = 0.05; $0.fruitSeasons = ["summer", "fall"] }),
    ("Ficus microcarpa", { $0.leaf = .broadleaf; $0.leafScale = 0.7 }),
    ("Ficus pumila", { $0.leaf = .smallleaf }),
    ("Persea", { $0.leaf = .broadleaf; $0.leafScale = 1.3; $0.fruit = "#3a4a22"; $0.fruitSize = 0.09; $0.fruitSeasons = ["spring", "summer", "fall"] }),
    ("Mangifera", { $0.leaf = .narrow; $0.leafScale = 1.4; $0.flower = .ball; $0.flowerCells = [1]; $0.fruit = "#e8a030"; $0.fruitSize = 0.1; $0.fruitSeasons = ["summer"] }),
    ("Punica", { $0.leaf = .narrow; $0.leafScale = 0.7; $0.flower = .trumpet; $0.flowerCells = [1]; $0.flowerScale = 0.6; $0.fruit = "#b01c24"; $0.fruitSize = 0.09; $0.fruitSeasons = ["fall"] }),
    ("Diospyros", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [2]; $0.fruit = "#f08020"; $0.fruitSize = 0.07; $0.fruitSeasons = ["fall"] }),
    ("Carya", { $0.leaf = .compound; $0.leafScale = 1.2 }),
    ("Plumeria", { $0.leaf = .narrow; $0.leafScale = 1.6; $0.flower = .blossom; $0.flowerCells = [1]; $0.flowerScale = 1.2; $0.bark = .smooth }),
    ("Heptapleurum", { $0.leaf = .broadleaf }),
    // conifers
    ("Picea", { $0.leaf = .conifer; $0.leafCells = [0, 1]; $0.shell = .needle }),
    ("Abies", { $0.leaf = .conifer; $0.leafCells = [2, 3]; $0.shell = .needle }),
    ("Pseudotsuga", { $0.leaf = .conifer; $0.leafCells = [2, 3]; $0.shell = .needle }),
    ("Tsuga", { $0.leaf = .conifer; $0.leafCells = [2, 3]; $0.shell = .needle }),
    ("Cedrus", { $0.leaf = .conifer; $0.leafCells = [0, 1]; $0.shell = .needle }),
    ("Sequoia", { $0.leaf = .conifer; $0.leafCells = [2, 3]; $0.shell = .needle; $0.bark = .fibrous }),
    ("Taxodium", { $0.leaf = .conifer; $0.leafCells = [2, 3]; $0.shell = .needle; $0.bark = .fibrous }),
    ("Metasequoia", { $0.leaf = .conifer; $0.leafCells = [2, 3]; $0.shell = .needle; $0.bark = .fibrous }),
    ("Pinus", { $0.leaf = .needle; $0.shell = .needle }),
    ("Taxus", { $0.leaf = .conifer; $0.leafCells = [2, 3]; $0.shell = .needle; $0.fruit = "#c81e2a"; $0.fruitSize = 0.02; $0.fruitSeasons = ["fall"] }),
    ("Thuja", { $0.leaf = .scale; $0.shell = .needle; $0.bark = .fibrous }),
    ("Cupressus", { $0.leaf = .scale; $0.shell = .needle }),
    ("Cuprocyparis", { $0.leaf = .scale; $0.shell = .needle }),
    ("Chamaecyparis", { $0.leaf = .scale; $0.shell = .needle }),
    ("Juniperus", { $0.leaf = .scale; $0.shell = .needle; $0.bark = .fibrous }),
    ("Podocarpus", { $0.leaf = .narrow; $0.leafScale = 0.6; $0.shell = .needle }),
    // palms and cycads
    ("Washingtonia robusta", { $0.leaf = .palmFan; $0.bark = .palmRing; $0.palm = P(trunkR: 0.22, fronds: 22, droop: 0.5, trunks: 1, skirt: true, curve: 0.04) }),
    ("Washingtonia filifera", { $0.leaf = .palmFan; $0.bark = .palmRing; $0.palm = P(trunkR: 0.42, fronds: 26, droop: 0.5, trunks: 1, skirt: true, curve: 0.02) }),
    ("Trachycarpus", { $0.leaf = .palmFan; $0.bark = .fibrous; $0.palm = P(trunkR: 0.12, fronds: 16, droop: 0.35, trunks: 1, curve: 0.05) }),
    ("Sabal", { $0.leaf = .palmFan; $0.bark = .palmBoot; $0.palm = P(trunkR: 0.24, fronds: 20, droop: 0.55, trunks: 1, curve: 0.04) }),
    ("Chamaerops", { $0.leaf = .palmFan; $0.bark = .fibrous; $0.palm = P(trunkR: 0.1, fronds: 12, droop: 0.25, trunks: 4, curve: 0.25) }),
    ("Bismarckia", { $0.leaf = .palmFan; $0.bark = .palmRing; $0.palm = P(trunkR: 0.35, fronds: 18, droop: 0.4, trunks: 1, curve: 0.02) }),
    ("Syagrus", { $0.leaf = .palmFeather; $0.bark = .palmRing; $0.palm = P(trunkR: 0.2, fronds: 14, droop: 0.85, trunks: 1, curve: 0.04, frondCell: 0) }),
    ("Phoenix", { $0.leaf = .palmFeather; $0.bark = .palmBoot; $0.palm = P(trunkR: 0.3, fronds: 28, droop: 0.35, trunks: 1, curve: 0.03, frondCell: 1) }),
    ("Phoenix canariensis", { $0.palm = P(trunkR: 0.45, fronds: 36, droop: 0.55, trunks: 1, curve: 0.02, frondCell: 1) }),
    ("Phoenix roebelenii", { $0.palm = P(trunkR: 0.07, fronds: 16, droop: 0.6, trunks: -3, curve: 0.12, frondCell: 0) }),
    ("Butia", { $0.leaf = .palmFeather; $0.bark = .palmBoot; $0.palm = P(trunkR: 0.3, fronds: 18, droop: 0.95, trunks: 1, curve: 0.03, frondCell: 1) }),
    ("Wodyetia", { $0.leaf = .palmFeather; $0.bark = .palmRing; $0.palm = P(trunkR: 0.15, fronds: 10, droop: 0.7, trunks: 1, crownshaft: "#6a8a40", curve: 0.03, frondCell: 0) }),
    ("Roystonea", { $0.leaf = .palmFeather; $0.bark = .smooth; $0.palm = P(trunkR: 0.3, fronds: 14, droop: 0.75, trunks: 1, crownshaft: "#5a8a3a", curve: 0.01, swollen: true, frondCell: 0) }),
    ("Dypsis", { $0.leaf = .palmFeather; $0.bark = .palmRing; $0.palm = P(trunkR: 0.04, fronds: 6, droop: 0.6, trunks: 7, curve: 0.18, frondCell: 0) }),
    ("Cocos", { $0.leaf = .palmFeather; $0.bark = .palmRing; $0.palm = P(trunkR: 0.2, fronds: 20, droop: 0.9, trunks: 1, curve: 0.25, frondCell: 0); $0.fruit = "#6a7a2a"; $0.fruitSize = 0.25; $0.fruitSeasons = ["spring", "summer", "fall", "winter"] }),
    ("Cycas", { $0.leaf = .palmFeather; $0.bark = .palmBoot; $0.palm = P(trunkR: 0.15, fronds: 24, droop: 0.15, trunks: 1, curve: 0.02, frondCell: 1) }),
    ("Zamia", { $0.leaf = .palmFeather; $0.bark = .palmBoot; $0.palm = P(trunkR: 0.06, fronds: 16, droop: 0.2, trunks: 1, curve: 0, frondCell: 1) }),
    ("Dicksonia", { $0.leaf = .fern; $0.leafCells = [1]; $0.bark = .fibrous; $0.palm = P(trunkR: 0.18, fronds: 16, droop: 0.6, trunks: 1, curve: 0.03, frondCell: 1) }),
    // shrubs
    ("Buxus", { $0.leaf = .smallleaf; $0.shell = .leaf }),
    ("Ilex", { $0.leaf = .broadleaf; $0.leafScale = 0.8; $0.fruit = "#c01818"; $0.fruitSize = 0.03; $0.fruitSeasons = ["fall", "winter"] }),
    ("Ilex crenata", { $0.leaf = .smallleaf; $0.fruit = nil }),
    ("Ilex glabra", { $0.leaf = .smallleaf; $0.fruit = nil }),
    ("Ilex vomitoria", { $0.leaf = .smallleaf; $0.fruit = "#c82020" }),
    ("Rhododendron", { $0.leaf = .broadleaf; $0.flower = .ball; $0.flowerCells = [0]; $0.flowerScale = 0.8; $0.flowerDensity = 1.2 }),
    ("Rhododendron Encore", { $0.leaf = .broadleaf; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.5 }),
    ("Rhododendron pulchrum", { $0.leaf = .broadleaf; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.6 }),
    ("Hydrangea", { $0.leaf = .broadleaf; $0.leafScale = 1.15; $0.flower = .ball; $0.flowerCells = [0]; $0.flowerScale = 1.1 }),
    ("Hydrangea paniculata", { $0.flower = .ball; $0.flowerCells = [1]; $0.flowerScale = 1.2; $0.flowerDensity = 1.3 }),
    ("Hydrangea quercifolia", { $0.leaf = .lobed; $0.leafCells = [2, 3]; $0.leafScale = 1.2; $0.flower = .ball; $0.flowerCells = [1] }),
    ("Hydrangea anomala", { $0.flower = .ball; $0.flowerCells = [0]; $0.flowerScale = 0.8 }),
    ("Rosa", { $0.leaf = .compound; $0.leafScale = 0.7; $0.flower = .ball; $0.flowerCells = [3]; $0.flowerScale = 0.55; $0.flowerDensity = 1.3 }),
    ("Rosa rugosa", { $0.fruit = "#d0301e"; $0.fruitSize = 0.025; $0.fruitSeasons = ["fall"] }),
    ("Syringa meyeri", { $0.leaf = .round; $0.leafScale = 0.7 }),
    ("Forsythia", { $0.leaf = .broadleaf; $0.flower = .blossom; $0.flowerCells = [2]; $0.flowerDensity = 1.8 }),
    ("Spiraea", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [3] }),
    ("Spiraea vanhouttei", { $0.flower = .blossom; $0.flowerCells = [0]; $0.flowerDensity = 1.6 }),
    ("Weigela", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [2]; $0.flowerDensity = 1.3 }),
    ("Buddleja", { $0.leaf = .narrow; $0.flower = .ball; $0.flowerCells = [1]; $0.flowerScale = 0.9 }),
    ("Gardenia", { $0.leaf = .broadleaf; $0.flower = .ball; $0.flowerCells = [3]; $0.flowerScale = 0.7 }),
    ("Camellia", { $0.leaf = .broadleaf; $0.flower = .ball; $0.flowerCells = [3]; $0.flowerScale = 0.8 }),
    ("Abelia", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [2] }),
    ("Dasiphora", { $0.leaf = .compound; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [0] }),
    ("Fothergilla", { $0.leaf = .round; $0.flower = .spike; $0.flowerCells = [3]; $0.flowerScale = 0.6 }),
    ("Clethra", { $0.leaf = .broadleaf; $0.flower = .spike; $0.flowerCells = [1] }),
    ("Callistemon", { $0.leaf = .narrow; $0.flower = .spike; $0.flowerCells = [3] }),
    ("Callicarpa", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [1]; $0.fruit = "#9a3ab8"; $0.fruitSize = 0.035; $0.fruitSeasons = ["fall"] }),
    ("Hamamelis", { $0.leaf = .round; $0.flower = .blossom; $0.flowerCells = [2]; $0.flowerDensity = 1.6 }),
    ("Pieris", { $0.leaf = .narrow; $0.flower = .spike; $0.flowerCells = [1] }),
    ("Caesalpinia", { $0.leaf = .compound; $0.flower = .cluster; $0.flowerCells = [2] }),
    ("Ceanothus", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [3]; $0.flowerDensity = 1.6 }),
    ("Leucophyllum", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [0] }),
    ("Calliandra", { $0.leaf = .compound; $0.flower = .cluster; $0.flowerCells = [3] }),
    ("Rhaphiolepis", { $0.leaf = .broadleaf; $0.leafScale = 0.7; $0.flower = .cluster; $0.flowerCells = [0] }),
    ("Loropetalum", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [1]; $0.flowerDensity = 1.4 }),
    ("Hibiscus", { $0.leaf = .broadleaf; $0.flower = .trumpet; $0.flowerCells = [1] }),
    ("Nerium", { $0.leaf = .narrow; $0.flower = .cluster; $0.flowerCells = [0] }),
    ("Plumbago", { $0.leaf = .round; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.3 }),
    ("Viburnum", { $0.leaf = .broadleaf; $0.flower = .ball; $0.flowerCells = [0]; $0.flowerScale = 0.8 }),
    ("Viburnum odoratissimum", { $0.leafScale = 1.2 }),
    ("Hamelia", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [2] }),
    ("Ixora", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [3] }),
    ("Ligustrum", { $0.leaf = .broadleaf; $0.leafScale = 0.7; $0.flower = .ball; $0.flowerCells = [1]; $0.flowerScale = 0.6 }),
    ("Photinia", { $0.leaf = .broadleaf }),
    ("Syzygium", { $0.leaf = .broadleaf; $0.leafScale = 0.7 }),
    ("Clusia", { $0.leaf = .round }),
    ("Chrysobalanus", { $0.leaf = .round }),
    ("Morella", { $0.leaf = .narrow }),
    ("Pittosporum", { $0.leaf = .broadleaf; $0.leafScale = 0.8; $0.flower = .cluster; $0.flowerCells = [1]; $0.flowerDensity = 0.6 }),
    ("Nandina", { $0.leaf = .compound; $0.flower = .ball; $0.flowerCells = [1]; $0.flowerScale = 0.6; $0.fruit = "#c81e1e"; $0.fruitSize = 0.03; $0.fruitSeasons = ["fall", "winter"] }),
    ("Euonymus", { $0.leaf = .broadleaf; $0.leafScale = 0.6 }),
    ("Larrea", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [1] }),
    ("Heteromeles", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [1]; $0.fruit = "#c81e1e"; $0.fruitSize = 0.03; $0.fruitSeasons = ["fall", "winter"] }),
    ("Arctostaphylos", { $0.leaf = .round; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [2]; $0.bark = .smooth }),
    ("Arctostaphylos uva-ursi", { $0.leaf = .smallleaf; $0.fruit = "#c02020"; $0.fruitSize = 0.02; $0.fruitSeasons = ["fall", "winter"] }),
    ("Mahonia", { $0.leaf = .broadleaf; $0.flower = .spike; $0.flowerCells = [1]; $0.fruit = "#3a3a8a"; $0.fruitSize = 0.025; $0.fruitSeasons = ["summer"] }),
    ("Berberis", { $0.leaf = .smallleaf; $0.fruit = "#c02020"; $0.fruitSize = 0.02; $0.fruitSeasons = ["fall", "winter"] }),
    ("Physocarpus", { $0.leaf = .lobed; $0.leafCells = [0, 1]; $0.leafScale = 0.7; $0.flower = .ball; $0.flowerCells = [0]; $0.flowerScale = 0.5 }),
    ("Cotinus", { $0.leaf = .round; $0.flower = .plume; $0.flowerCells = [2]; $0.flowerScale = 1.2; $0.flowerDensity = 1.4 }),
    ("Salvia rosmarinus", { $0.leaf = .conifer; $0.leafCells = [2, 3]; $0.flower = .cluster; $0.flowerCells = [1] }),
    ("Westringia", { $0.leaf = .conifer; $0.leafCells = [2, 3]; $0.flower = .cluster; $0.flowerCells = [1] }),
    ("Vaccinium", { $0.leaf = .broadleaf; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [2]; $0.fruit = "#3a4a8a"; $0.fruitSize = 0.02; $0.fruitSeasons = ["summer"] }),
    ("Crassula", { $0.leaf = .succulent; $0.flower = .cluster; $0.flowerCells = [1] }),
    ("Codiaeum", { $0.leaf = .broadleaf; $0.leafScale = 1.2 }),
    // perennials and annuals
    ("Lavandula", { $0.leaf = .narrow; $0.leafScale = 0.5; $0.flower = .spike; $0.flowerCells = [0]; $0.flowerDensity = 1.4 }),
    ("Salvia", { $0.leaf = .narrow; $0.leafScale = 0.6; $0.flower = .spike; $0.flowerCells = [1] }),
    ("Salvia greggii", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [2]; $0.flowerDensity = 1.3 }),
    ("Salvia yangii", { $0.leaf = .narrow; $0.leafScale = 0.5; $0.flower = .spike; $0.flowerCells = [1] }),
    ("Nepeta", { $0.leaf = .smallleaf; $0.flower = .spike; $0.flowerCells = [1]; $0.flowerDensity = 1.4 }),
    ("Echinacea", { $0.leaf = .narrow; $0.flower = .daisy; $0.flowerCells = [1] }),
    ("Rudbeckia", { $0.leaf = .broadleaf; $0.leafScale = 0.7; $0.flower = .daisy; $0.flowerCells = [2] }),
    ("Leucanthemum", { $0.leaf = .narrow; $0.flower = .daisy; $0.flowerCells = [0] }),
    ("Hemerocallis", { $0.leaf = .grass; $0.grass = .strap; $0.flower = .trumpet; $0.flowerCells = [0] }),
    ("Hosta", { $0.leaf = .bigleaf; $0.leafCells = [0]; $0.flower = .spike; $0.flowerCells = [1]; $0.flowerScale = 0.8 }),
    ("Hosta 'Sum", { $0.leafCells = [2] }),
    ("Heuchera", { $0.leaf = .bigleaf; $0.leafCells = [2]; $0.flower = .cluster; $0.flowerCells = [1]; $0.flowerDensity = 0.5 }),
    ("Astilbe", { $0.leaf = .compound; $0.leafScale = 0.6; $0.flower = .spike; $0.flowerCells = [2] }),
    ("Paeonia", { $0.leaf = .compound; $0.flower = .ball; $0.flowerCells = [3]; $0.flowerScale = 1.4 }),
    ("Iris", { $0.leaf = .grass; $0.grass = .strap; $0.flower = .trumpet; $0.flowerCells = [0] }),
    ("Agapanthus", { $0.leaf = .grass; $0.grass = .strap; $0.flower = .ball; $0.flowerCells = [2] }),
    ("Phlox paniculata", { $0.leaf = .narrow; $0.flower = .ball; $0.flowerCells = [0]; $0.flowerScale = 0.8 }),
    ("Phlox subulata", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.8 }),
    ("Monarda", { $0.leaf = .broadleaf; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [3] }),
    ("Achillea", { $0.leaf = .compound; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [3] }),
    ("Coreopsis", { $0.leaf = .narrow; $0.leafScale = 0.5; $0.flower = .daisy; $0.flowerCells = [3]; $0.flowerDensity = 1.4 }),
    ("Gaillardia", { $0.leaf = .narrow; $0.leafScale = 0.6; $0.flower = .daisy; $0.flowerCells = [3]; $0.flowerDensity = 1.4 }),
    ("Penstemon", { $0.leaf = .narrow; $0.flower = .spike; $0.flowerCells = [1] }),
    ("Kniphofia", { $0.leaf = .grass; $0.grass = .strap; $0.flower = .spike; $0.flowerCells = [3] }),
    ("Helleborus", { $0.leaf = .lobed; $0.leafCells = [0, 1]; $0.flower = .blossom; $0.flowerCells = [1] }),
    ("Lamprocapnos", { $0.leaf = .compound; $0.flower = .cluster; $0.flowerCells = [2] }),
    ("Aquilegia", { $0.leaf = .compound; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [2] }),
    ("Eutrochium", { $0.leaf = .narrow; $0.flower = .cluster; $0.flowerCells = [3]; $0.flowerScale = 1.5 }),
    ("Asclepias", { $0.leaf = .narrow; $0.flower = .cluster; $0.flowerCells = [3] }),
    ("Hylotelephium", { $0.leaf = .succulent; $0.flower = .cluster; $0.flowerCells = [3]; $0.flowerDensity = 1.3 }),
    ("Sedum", { $0.leaf = .succulent; $0.flower = .cluster; $0.flowerCells = [1] }),
    ("Allium", { $0.leaf = .grass; $0.flower = .ball; $0.flowerCells = [2]; $0.flowerScale = 1.1 }),
    ("Baptisia", { $0.leaf = .compound; $0.flower = .spike; $0.flowerCells = [1] }),
    ("Baileya", { $0.leaf = .smallleaf; $0.flower = .daisy; $0.flowerCells = [3]; $0.flowerDensity = 1.3 }),
    ("Lantana", { $0.leaf = .broadleaf; $0.leafScale = 0.5; $0.flower = .cluster; $0.flowerCells = [3]; $0.flowerDensity = 1.3 }),
    ("Petunia", { $0.leaf = .broadleaf; $0.leafScale = 0.5; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.6 }),
    ("Tagetes", { $0.leaf = .compound; $0.leafScale = 0.5; $0.flower = .ball; $0.flowerCells = [3]; $0.flowerScale = 0.5; $0.flowerDensity = 1.5 }),
    ("Impatiens", { $0.leaf = .broadleaf; $0.leafScale = 0.5; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.5 }),
    ("Begonia", { $0.leaf = .round; $0.leafScale = 0.5; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.4 }),
    ("Zinnia", { $0.leaf = .narrow; $0.flower = .daisy; $0.flowerCells = [3] }),
    ("Pelargonium", { $0.leaf = .round; $0.leafScale = 0.6; $0.flower = .ball; $0.flowerCells = [0]; $0.flowerScale = 0.5 }),
    ("Coleus", { $0.leaf = .broadleaf; $0.leafScale = 0.7 }),
    ("Lobularia", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [1]; $0.flowerDensity = 1.8 }),
    ("Antirrhinum", { $0.leaf = .narrow; $0.flower = .spike; $0.flowerCells = [1] }),
    ("Jacobaea", { $0.leaf = .lobed; $0.leafCells = [2, 3]; $0.leafScale = 0.5 }),
    ("Viola", { $0.leaf = .round; $0.leafScale = 0.5; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.5 }),
    ("Catharanthus", { $0.leaf = .broadleaf; $0.leafScale = 0.5; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.4 }),
    ("Helianthus", { $0.leaf = .broadleaf; $0.leafScale = 1.3; $0.flower = .daisy; $0.flowerCells = [2]; $0.flowerScale = 2.2 }),
    ("Cosmos", { $0.leaf = .compound; $0.leafScale = 0.6; $0.flower = .daisy; $0.flowerCells = [0] }),
    ("Eschscholzia", { $0.leaf = .compound; $0.leafScale = 0.5; $0.flower = .blossom; $0.flowerCells = [1]; $0.flowerDensity = 1.4 }),
    ("Phormium", { $0.leafStyle = .strap }),
    // grasses
    ("Calamagrostis", { $0.leaf = .grass; $0.grass = .upright; $0.flower = .plume; $0.flowerCells = [1] }),
    ("Miscanthus", { $0.leaf = .grass; $0.grass = .arching; $0.flower = .plume; $0.flowerCells = [0] }),
    ("Festuca", { $0.leaf = .grass; $0.grass = .tuft; $0.flower = .plume; $0.flowerCells = [1]; $0.flowerScale = 0.5 }),
    ("Muhlenbergia capillaris", { $0.leaf = .grass; $0.grass = .tuft; $0.flower = .plume; $0.flowerCells = [2]; $0.flowerDensity = 1.8 }),
    ("Muhlenbergia rigens", { $0.leaf = .grass; $0.grass = .tuft; $0.flower = .plume; $0.flowerCells = [1] }),
    ("Pennisetum", { $0.leaf = .grass; $0.grass = .arching; $0.flower = .plume; $0.flowerCells = [3] }),
    ("Panicum", { $0.leaf = .grass; $0.grass = .upright; $0.flower = .plume; $0.flowerCells = [2] }),
    ("Schizachyrium", { $0.leaf = .grass; $0.grass = .upright; $0.flower = .plume; $0.flowerCells = [2] }),
    ("Sporobolus", { $0.leaf = .grass; $0.grass = .tuft; $0.flower = .plume; $0.flowerCells = [2] }),
    ("Nassella", { $0.leaf = .grass; $0.grass = .tuft; $0.flower = .plume; $0.flowerCells = [2] }),
    ("Hakonechloa", { $0.leaf = .grass; $0.grass = .arching }),
    ("Cortaderia", { $0.leaf = .grass; $0.grass = .arching; $0.flower = .plume; $0.flowerCells = [0]; $0.flowerScale = 1.4 }),
    ("Carex", { $0.leaf = .grass; $0.grass = .arching }),
    ("Helictotrichon", { $0.leaf = .grass; $0.grass = .tuft; $0.flower = .plume; $0.flowerCells = [1] }),
    ("Chasmanthium", { $0.leaf = .grass; $0.grass = .arching; $0.flower = .plume; $0.flowerCells = [2] }),
    ("Liriope", { $0.leaf = .grass; $0.grass = .strap; $0.flower = .spike; $0.flowerCells = [1]; $0.flowerScale = 0.6 }),
    ("Ophiopogon", { $0.leaf = .grass; $0.grass = .strap }),
    // groundcovers
    ("Thymus", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [1]; $0.flowerDensity = 1.5 }),
    ("Vinca", { $0.leaf = .broadleaf; $0.leafScale = 0.5; $0.flower = .cluster; $0.flowerCells = [0] }),
    ("Pachysandra", { $0.leaf = .broadleaf; $0.leafScale = 0.6; $0.flower = .spike; $0.flowerCells = [1]; $0.flowerScale = 0.4 }),
    ("Ajuga", { $0.leaf = .round; $0.leafScale = 0.6; $0.flower = .spike; $0.flowerCells = [1]; $0.flowerScale = 0.4 }),
    ("Lysimachia", { $0.leaf = .round; $0.leafScale = 0.4 }),
    ("Stachys", { $0.leaf = .broadleaf; $0.leafScale = 0.6; $0.flower = .spike; $0.flowerCells = [1]; $0.flowerScale = 0.5 }),
    ("Trachelospermum", { $0.leaf = .broadleaf; $0.leafScale = 0.6; $0.flower = .cluster; $0.flowerCells = [0] }),
    ("Delosperma", { $0.leaf = .succulent; $0.flower = .daisy; $0.flowerCells = [3]; $0.flowerDensity = 1.6 }),
    ("Cerastium", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerDensity = 1.5 }),
    ("Galium", { $0.leaf = .smallleaf; $0.flower = .cluster; $0.flowerCells = [1] }),
    ("Arachis", { $0.leaf = .round; $0.leafScale = 0.5; $0.flower = .cluster; $0.flowerCells = [0] }),
    // ferns
    ("Nephrolepis", { $0.leaf = .fern; $0.leafCells = [0] }),
    ("Athyrium", { $0.leaf = .fern; $0.leafCells = [1] }),
    ("Matteuccia", { $0.leaf = .fern; $0.leafCells = [1] }),
    ("Polystichum", { $0.leaf = .fern; $0.leafCells = [0] }),
    ("Dryopteris", { $0.leaf = .fern; $0.leafCells = [1] }),
    ("Osmundastrum", { $0.leaf = .fern; $0.leafCells = [1] }),
    ("Adiantum", { $0.leaf = .fern; $0.leafCells = [1] }),
    ("Cyrtomium", { $0.leaf = .fern; $0.leafCells = [0] }),
    ("Asparagus", { $0.leaf = .conifer; $0.leafCells = [2, 3] }),
    // vines
    ("Clematis", { $0.leaf = .broadleaf; $0.flower = .blossom; $0.flowerCells = [1]; $0.flowerScale = 1.2 }),
    ("Wisteria", { $0.leaf = .compound; $0.flower = .spike; $0.flowerCells = [1]; $0.hanging = true; $0.flowerDensity = 1.5; $0.bark = .smooth }),
    ("Bougainvillea", { $0.leaf = .round; $0.leafScale = 0.7; $0.flower = .blossom; $0.flowerCells = [0]; $0.flowerDensity = 1.8 }),
    ("Hedera", { $0.leaf = .lobed; $0.leafCells = [0, 1]; $0.leafScale = 0.6 }),
    ("Parthenocissus tricuspidata", { $0.leaf = .lobed; $0.leafCells = [0, 1] }),
    ("Parthenocissus quinquefolia", { $0.leaf = .compound }),
    ("Gelsemium", { $0.leaf = .narrow; $0.flower = .cluster; $0.flowerCells = [2]; $0.flowerDensity = 1.4 }),
    ("Campsis", { $0.leaf = .compound; $0.flower = .cluster; $0.flowerCells = [2] }),
    ("Lonicera", { $0.leaf = .round; $0.flower = .cluster; $0.flowerCells = [2] }),
    ("Passiflora", { $0.leaf = .lobed; $0.leafCells = [0, 1]; $0.flower = .blossom; $0.flowerCells = [1] }),
    ("Mandevilla", { $0.leaf = .broadleaf; $0.flower = .cluster; $0.flowerCells = [0]; $0.flowerScale = 1.4 }),
    // tropicals
    ("Musa", { $0.leaf = .banana; $0.leafCells = [0] }),
    ("Strelitzia", { $0.leaf = .banana; $0.leafCells = [1]; $0.flower = .trumpet; $0.flowerCells = [3] }),
    ("Strelitzia nicolai", { $0.leaf = .banana; $0.leafCells = [0]; $0.bark = .smooth }),
    ("Colocasia", { $0.leaf = .bigleaf; $0.leafCells = [1] }),
    ("Canna", { $0.leaf = .banana; $0.leafCells = [1]; $0.flower = .trumpet; $0.flowerCells = [0] }),
    ("Heliconia", { $0.leaf = .banana; $0.leafCells = [1]; $0.flower = .spike; $0.flowerCells = [3] }),
    ("Thaumatophyllum", { $0.leaf = .bigleaf; $0.leafCells = [3] }),
    ("Cordyline", { $0.leafStyle = .strap }),
    ("Cordyline fruticosa", { $0.leafStyle = .vase }),
    // succulents and cacti
    ("Agave", { $0.leafStyle = .agave }),
    ("Aloe", { $0.leafStyle = .aloe; $0.flower = .spike; $0.flowerCells = [3] }),
    ("Dracaena", { $0.leafStyle = .sword }),
    ("Aechmea", { $0.leafStyle = .vase; $0.flower = .cluster; $0.flowerCells = [3] }),
    ("Fouquieria", { $0.leafStyle = .cane; $0.flower = .spike; $0.flowerCells = [3] }),
    ("Yucca", { $0.flower = .ball; $0.flowerCells = [1]; $0.bark = .fibrous }),
    ("Hesperaloe", { $0.flower = .spike; $0.flowerCells = [1] }),
    ("Dasylirion", { $0.flower = .spike; $0.flowerCells = [1] }),
    ("Beaucarnea", { $0.bark = .rough }),
    ("Echinocactus", { $0.spine = "#e8d070"; $0.flower = .blossom; $0.flowerCells = [1] }),
    ("Ferocactus", { $0.spine = "#c08060"; $0.flower = .blossom; $0.flowerCells = [1] }),
    ("Echinocereus", { $0.spine = "#e0d8c0"; $0.flower = .blossom; $0.flowerCells = [1] }),
    ("Mammillaria", { $0.spine = "#f0ece0"; $0.flower = .blossom; $0.flowerCells = [1] }),
    ("Carnegiea", { $0.spine = "#c8c0a0"; $0.flower = .blossom; $0.flowerCells = [1] }),
    ("Stenocereus", { $0.spine = "#b0a890"; $0.flower = .blossom; $0.flowerCells = [1] }),
    ("Pachycereus", { $0.spine = "#e8e4d8"; $0.flower = .blossom; $0.flowerCells = [1] }),
    ("Opuntia", { $0.spine = "#d8d0b0"; $0.flower = .blossom; $0.flowerCells = [1]; $0.fruit = "#9a1f50"; $0.fruitSize = 0.05; $0.fruitSeasons = ["fall"] }),
    ("Echeveria", { $0.flower = .cluster; $0.flowerCells = [2] }),
    ("Aeonium", { $0.flower = .ball; $0.flowerCells = [1] }),
    ("Sempervivum", { $0.flower = .cluster; $0.flowerCells = [0] }),
]

private func normalizeName(_ b: String) -> String {
    var s = b.replacingOccurrences(of: "\u{00D7}", with: "")
    s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    return s.trimmingCharacters(in: .whitespaces)
}

private func matches(_ name: String, _ prefix: String) -> Bool {
    guard name.hasPrefix(prefix) else { return false }
    let rest = name.dropFirst(prefix.count)
    guard let next = rest.first else { return true }
    if next == " " || next == "'" || prefix.hasSuffix("'") || prefix.contains("'") { return true }
    return !(next.isASCII && next.isLetter)
}

private func formDefaults(_ def: PlantDef) -> Traits {
    let f = def.form, c = def.category
    var leaf = LeafKind.broadleaf
    if f == "pyramidal-conifer" || f == "columnar-conifer" { leaf = .conifer }
    else if f == "pine" { leaf = .needle }
    else if f == "fan-palm" { leaf = .palmFan }
    else if f == "feather-palm" { leaf = .palmFeather }
    else if f == "grass-clump" { leaf = .grass }
    else if f == "fern" { leaf = .fern }
    else if f == "bamboo" { leaf = .narrow }
    else if f == "banana" { leaf = .banana }
    else if f == "boxwood" || f == "hedge-block" || f.hasPrefix("topiary") { leaf = .smallleaf }
    else if f == "groundcover-mat" { leaf = .smallleaf }
    else if f == "tall-flower" { leaf = .narrow }
    var flower = FlowerKind.cluster
    if ["shade-tree", "ornamental-tree", "evergreen-tree", "fruit-tree"].contains(c) { flower = .blossom }
    else if c == "perennial" || c == "annual" { flower = f == "tall-flower" ? .daisy : .cluster }
    else if c == "grass" { flower = .plume }
    else if c == "rose" { flower = .ball }
    else if c == "tropical" { flower = .trumpet }
    else if c == "succulent" || c == "cactus" { flower = .blossom }
    var bark = BarkKind.rough
    if f == "fan-palm" || f == "feather-palm" { bark = .palmRing } else if f == "multi-stem-tree" { bark = .smooth }
    let isNeedle = [LeafKind.conifer, .needle, .scale].contains(leaf)
    return Traits(leaf: leaf, leafCells: nil, leafScale: 1, flower: flower, flowerCells: c == "rose" ? [3] : nil, flowerScale: 1, flowerDensity: 1,
                  bark: bark, shell: isNeedle ? .needle : .leaf, fruit: nil, fruitSize: 0.05,
                  fruitSeasons: def.evergreen ? ["fall", "winter"] : ["summer", "fall"], spine: nil,
                  marcescent: false, colorMix: false, hanging: false, grass: .arching, palm: nil, leafStyle: nil)
}

@MainActor private var traitCache: [String: Traits] = [:]

@MainActor func plantTraits(_ def: PlantDef) -> Traits {
    let key = def.id + "|" + def.botanical + "|" + def.form + "|" + def.category
    if let t = traitCache[key] { return t }
    var t = formDefaults(def)
    let name = normalizeName(def.botanical)
    let hits = GENUS.filter { matches(name, normalizeName($0.0)) }
        .enumerated().sorted { a, b in a.element.0.count != b.element.0.count ? a.element.0.count < b.element.0.count : a.offset < b.offset }
    for h in hits { h.element.1(&t) }
    if t.leaf == .conifer || t.leaf == .needle || t.leaf == .scale { t.shell = .needle }
    if (def.form == "fan-palm" || def.form == "feather-palm") && t.palm == nil {
        t.palm = PalmTraits(trunkR: max(0.06, min(0.4, def.height * 0.012 + def.spread * 0.02)), fronds: def.form == "fan-palm" ? 18 : 16,
                            droop: 0.5, trunks: 1, curve: 0.03, frondCell: def.form == "feather-palm" ? 0 : nil)
    }
    if def.form == "feather-palm" && t.leaf != .fern { t.leaf = .palmFeather }
    if def.form == "fan-palm" { t.leaf = .palmFan }
    if def.tags?.contains("color-mix") == true { t.colorMix = true }
    traitCache[key] = t
    return t
}
