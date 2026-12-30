class_name MapCatalog
extends RefCounted
# The maps the player can choose in the game, with places to start from (ids of landmarks), and the last choice

const SETTINGS := "user://settings.cfg"
const MAPS := [
	{
		"id": "tatry", "name": "Západné a Vysoké Tatry", "about": "Skutočný terén 1:1, 61 × 20 km, všetky značené chodníky",
		"starts": [
			["sliezsky_dom", "Sliezsky dom"], ["strbske_pleso", "Štrbské pleso"], ["hrebienok", "Hrebienok"],
			["stary_smokovec", "Starý Smokovec"], ["tatranska_lomnica", "Tatranská Lomnica"], ["tatranska_kotlina", "Tatranská Kotlina"],
			["zdiar", "Ždiar"], ["tatranska_javorina", "Tatranská Javorina"], ["podbanske", "Podbanské"],
			["ziarska_chata", "Žiarska chata"], ["tatliakova_chata", "Ťatliakova chata (Roháče)"], ["zuberec_2", "Zuberec"], ["jalovec", "Jalovec"]
		]
	},
	{
		"id": "nizke_tatry", "name": "Nízke Tatry", "about": "Skutočný terén 1:1, 77 × 26 km, celý hrebeň od Donovál po Telgárt",
		"starts": [
			["chopok", "Chopok"], ["kamenna_chata", "Kamenná chata pod Chopkom"], ["jasna", "Jasná"], ["demanovska_dolina", "Demänovská Dolina"], ["chata_kosodrevina", "Kosodrevina (juh Chopku)"],
			["stefanikova_chata", "Chata M. R. Štefánika"], ["donovaly", "Donovaly"], ["durkova", "Útulňa Ďurková"], ["certovica", "Čertovica"],
			["liptovska_teplicka", "Liptovská Teplička"], ["andrejcova", "Útulňa Andrejcová"], ["telgart", "Telgárt"]
		]
	},
	{
		"id": "slovensky_raj", "name": "Slovenský raj", "about": "Skutočný terén 1:1, 20 × 15 km, rokliny, rebríky a lávky",
		"starts": [
			["podlesok", "Podlesok"], ["sucha_bela", "Suchá Belá"], ["hrdlo_hornadu", "Prielom Hornádu"], ["klastorisko", "Kláštorisko"], ["cingov", "Čingov"],
			["tomasovsky_vyhlad", "Tomášovský výhľad"], ["letanovsky_mlyn", "Letanovský mlyn"], ["piecky", "Piecky"], ["velky_sokol", "Veľký Sokol"], ["kysel", "Kyseľ"],
			["sokolia_dolina_dolny_koniec", "Sokolia dolina"], ["zejmarska_roklina_dolny_koniec", "Zejmarská roklina"], ["geravy", "Geravy"], ["dobsinska_ladova_jaskyna", "Dobšinská ľadová jaskyňa"]
		]
	},
	{
		"id": "velicka", "name": "Velická dolina", "about": "Podrobný terén 3,5 m, 7 × 7 km pod Gerlachom",
		"starts": [["sliezsky_dom", "Sliezsky dom"], ["polianka", "Tatranská Polianka"], ["polsky_hreben", "Poľský hrebeň"]]
	},
	{
		"id": "teryho", "name": "Téryho chata a Priečne sedlo", "about": "Podrobný terén 3,5 m, 7 × 7 km nad Hrebienkom",
		"starts": [["teryho_chata", "Téryho chata"], ["stary_smokovec", "Starý Smokovec"], ["hrebienok", "Hrebienok"], ["zbojnicka_chata", "Zbojnícka chata"]]
	},
	{
		"id": "wilderness", "name": "Vymyslená dolina", "about": "Ručne tvorený svet s jaskyňami, zvieratami a lávkami, 1,4 × 1,4 km",
		"starts": [["", "Pri vstupe do doliny"]]
	}
]

# The choice made in the game; it survives the reload of the scene
static var chosen_map := ""
static var chosen_start := ""

static func get_map(id: String) -> Dictionary:
	for m in MAPS:
		if m["id"] == id:
			return m
	return {}

static func last_map() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS) != OK:
		return ""
	var id := String(cfg.get_value("map", "last", ""))
	return id if not get_map(id).is_empty() else ""

static func remember(id: String) -> void:
	save_setting("map", "last", id)

static func setting(section: String, key: String, fallback: Variant) -> Variant:
	var cfg := ConfigFile.new()
	return cfg.get_value(section, key, fallback) if cfg.load(SETTINGS) == OK else fallback

static func save_setting(section: String, key: String, value: Variant) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS) # keeps other settings; a missing file is fine
	cfg.set_value(section, key, value)
	if cfg.save(SETTINGS) != OK:
		push_warning("Failed to save %s" % SETTINGS)
