//
//  VectorTilePaperPalette.swift
//  OpenHikes
//
//  OpenHikes Paper. Reserve the darkest warm ink for paths and summits.
//  Roads use pale ochres so the rust dashes stay distinct even where
//  the two meet. The left side of each pair is Carto's color.
//

nonisolated extension VectorTilePalette {
    static let paper = Self(
        name: "paper",
        isDark: false,
        shared: VectorTilePaperPalette.shared,
        roles: VectorTilePaperPalette.roles,
        otherwise: { rgb, _ in rgb }
    )
}

nonisolated enum VectorTilePaperPalette {
    typealias Pair = (carto: String, own: String)

    static let shared = ground + points
    static let roles: [VectorTilePalette.Role: [Pair]] = [
        .casing: casings,
        .halo: [("#FFFFFF", "#FFFCF1")],
        .line: lines,
        .pattern: patterns,
        .surface: surfaces,
        .text: ink,
    ]

    private static let ground: [Pair] = [
        ("#F2EFE9", "#FBF3DF"), // paper
        ("#AAD3DF", "#62A7C6"), // water
        ("#ADD19E", "#AFD3BD"), // woodland
        ("#CDEBB0", "#E5EAC2"), // meadow, a clearing in a wood
        ("#C8D7AB", "#CEDDB3"), // scrub
        ("#D6D99F", "#E5D8AC"), // heath
        ("#EEF0D5", "#F5E9BF"), // fields
        ("#F5DCBA", "#F2DDB5"), // farmyard
        ("#AEDFA3", "#C7DFAC"), // orchard
        ("#C9E1BF", "#D5E4BC"), // allotments
        ("#C8FACC", "#CBE3B9"), // park
        ("#DEF6C0", "#DDE9BD"), // campground
        ("#DFFCE2", "#DBE9CB"), // recreation ground
        ("#88E0BE", "#ACD8BB"), // pitch
        ("#AACBAF", "#C0D6B8"), // cemetery
        ("#90C17B", "#6AAA89"), // tree canopy
        ("#6B8D5E", "#477F69"), // trunk
        ("#EEE5DC", "#EAE2D4"), // rock and scree
        ("#DDECEC", "#E6F3F4"), // ice
        ("#FFF1BA", "#F7DFA7"), // beach
        ("#F5E9C6", "#F3DEAF"), // sand
        ("#E0DFDF", "#EEE8DB"), // settled ground
        ("#F2DAD9", "#EFE2C9"), // commercial
        ("#FFD6D1", "#F2DCC7"), // retail
        ("#EBDBE8", "#E1DFD9"), // industrial
        ("#E3CBDF", "#DED8D4"), // power station
        ("#FFFFE5", "#F8EDD5"), // school, hospital
        ("#DDDDE8", "#E3DFCF"), // pedestrian square
        ("#EEEEEE", "#E9E6DA"), // parking
        ("#D9D0C9", "#C7B6A1"), // building
        ("#C4B6AB", "#A89783"), // outline
    ]

    private static let lines: [Pair] = [
        ("#FA8072", "#943415"), // footpath, steps
        ("#BBBBBB", "#A69F96"), // closed footpath, distant road
        ("#996600", "#734E25"), // track
        ("#E2C5BB", "#BEB098"), // closed track
        ("#0000FF", "#485F98"), // cycleway
        ("#9999FF", "#A5A9C0"), // closed cycleway
        ("#008000", "#27614A"), // bridleway, protected area
        ("#AADDAA", "#94B49F"), // closed bridleway
        ("#8C6A4A", "#916336"), // contour
        ("#999999", "#777267"), // cliff, ridge
        ("#99CCFF", "#65A9C9"), // edge of ice
        ("#6666FF", "#304F82"), // ferry
        ("#8D618B", "#897389"), // border
        ("#845283", "#6B5169"),
    ]

    private static let patterns: [Pair] = [
        ("#6B8D5E", "#538B75"), // woodland
        ("#759E6C", "#799D6D"), // orchard
        ("#BBBB99", "#9EB285"), // scrub
        ("#CCCCCC", "#D1C8B9"), // rock and scree
        ("#999999", "#837A70"), // ridge
        ("#44AAFF", "#438EA9"), // wetland
        ("#77BB88", "#619C84"), // reeds
    ]

    private static let surfaces: [Pair] = [
        ("#E892A2", "#E6B784"), // motorway
        ("#F9B29C", "#EDC791"), // trunk
        ("#FCD6A4", "#F6DB9F"), // primary
        ("#F7FABF", "#FAEAC2"), // secondary
        ("#FFFFFF", "#FFFEF6"), // tertiary, minor streets
        ("#EDEDED", "#FCF8E9"), // living street
    ]

    private static let casings: [Pair] = [
        ("#DC2A67", "#A46A40"),
        ("#C84E2F", "#B58248"),
        ("#A06B00", "#B78E52"),
        ("#707D05", "#B8A479"),
        ("#8F8F8F", "#9C9280"),
        ("#BBBBBB", "#B8B09D"),
        ("#999999", "#ABA797"),
    ]

    private static let points: [Pair] = [
        ("#D08F55", "#80351C"), // summit, pass
        ("#6E441E", "#532D1F"), // their names
        ("#0092DA", "#155B67"), // hut, campsite, transport
        ("#0066FF", "#104855"), // their names
        ("#734A08", "#644222"), // amenities
        ("#7ABCEC", "#12648A"), // spring
        ("#4D80B3", "#115A7D"), // waterfall
        ("#0565BF", "#175986"), // water tap
        ("#0C8416", "#225E49"), // leisure
        ("#C77400", "#9C5617"), // food
        ("#AC39AC", "#865079"), // shop
        ("#993399", "#65395C"), // its name
    ]

    private static let ink: [Pair] = [
        ("#222222", "#122B2D"), // places
        ("#000000", "#343933"), // roads
        ("#444444", "#504C40"), // buildings
        ("#666666", "#4D554B"), // neighborhoods, lifts
        ("#999999", "#5F5343"), // ridge
        ("#9D6C9D", "#684A62"), // borders
        ("#4D80B3", "#063752"), // water
        ("#008000", "#24553D"), // protected areas
        ("#735237", "#633D27"), // height on a contour
        ("#B31806", "#7B2A12"), // a footpath's arrow
    ]
}
