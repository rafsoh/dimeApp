//
//  EmojiData.swift
//  DimeMac
//
//  Every emoji macOS 14 draws, in the system's order, with words to search by. Generated from the emoji-data
//  set (Unicode Emoji 15.0); one line each: group, tab, emoji, tab, search words. Kept as one string rather than
//  an array literal, which would take the compiler minutes to type-check.
//

enum EmojiData {
    static let table = """
smileys	😀	grinning grinning face
smileys	😃	smiley smiling face with open mouth
smileys	😄	smile smiling face with open mouth and smiling eyes
smileys	😁	grin grinning face with smiling eyes
smileys	😆	laughing satisfied smiling face with open mouth and tightly-closed eyes
smileys	😅	smiling face with open mouth and cold sweat sweat smile
smileys	🤣	rolling on the floor laughing
smileys	😂	face with tears of joy joy
smileys	🙂	slightly smiling face
smileys	🙃	upside down face upside-down face
smileys	🫠	melting face
smileys	😉	wink winking face
smileys	😊	blush smiling face with smiling eyes
smileys	😇	innocent smiling face with halo
smileys	🥰	smiling face with 3 hearts smiling face with smiling eyes and three hearts
smileys	😍	heart eyes smiling face with heart-shaped eyes
smileys	🤩	grinning face with star eyes star-struck
smileys	😘	face throwing a kiss kissing heart
smileys	😗	kissing kissing face
smileys	☺️	relaxed white smiling face
smileys	😚	kissing closed eyes kissing face with closed eyes
smileys	😙	kissing face with smiling eyes kissing smiling eyes
smileys	🥲	smiling face with tear
smileys	😋	face savouring delicious food yum
smileys	😛	face with stuck-out tongue stuck out tongue
smileys	😜	face with stuck-out tongue and winking eye stuck out tongue winking eye
smileys	🤪	grinning face with one large and one small eye zany face
smileys	😝	face with stuck-out tongue and tightly-closed eyes stuck out tongue closed eyes
smileys	🤑	money mouth face money-mouth face
smileys	🤗	hugging face
smileys	🤭	face with hand over mouth smiling face with smiling eyes and hand covering mouth
smileys	🫢	face with open eyes and hand over mouth
smileys	🫣	face with peeking eye
smileys	🤫	face with finger covering closed lips shushing face
smileys	🤔	thinking face
smileys	🫡	saluting face
smileys	🤐	zipper mouth face zipper-mouth face
smileys	🤨	face with one eyebrow raised face with raised eyebrow
smileys	😐	neutral face
smileys	😑	expressionless expressionless face
smileys	😶	face without mouth no mouth
smileys	🫥	dotted line face
smileys	😶‍🌫️	face in clouds
smileys	😏	smirk smirking face
smileys	😒	unamused unamused face
smileys	🙄	face with rolling eyes
smileys	😬	grimacing grimacing face
smileys	😮‍💨	face exhaling
smileys	🤥	lying face
smileys	🫨	shaking face
smileys	😌	relieved relieved face
smileys	😔	pensive pensive face
smileys	😪	sleepy sleepy face
smileys	🤤	drooling face
smileys	😴	sleeping sleeping face
smileys	😷	face with medical mask mask
smileys	🤒	face with thermometer
smileys	🤕	face with head bandage face with head-bandage
smileys	🤢	nauseated face
smileys	🤮	face vomiting face with open mouth vomiting
smileys	🤧	sneezing face
smileys	🥵	hot face overheated face
smileys	🥶	cold face freezing face
smileys	🥴	face with uneven eyes and wavy mouth woozy face
smileys	😵	dizzy face
smileys	😵‍💫	face with spiral eyes
smileys	🤯	exploding head shocked face with exploding head
smileys	🤠	face with cowboy hat
smileys	🥳	face with party horn and party hat partying face
smileys	🥸	disguised face
smileys	😎	smiling face with sunglasses sunglasses
smileys	🤓	nerd face
smileys	🧐	face with monocle
smileys	😕	confused confused face
smileys	🫤	face with diagonal mouth
smileys	😟	worried worried face
smileys	🙁	slightly frowning face
smileys	☹️	frowning face white frowning face
smileys	😮	face with open mouth open mouth
smileys	😯	hushed hushed face
smileys	😲	astonished astonished face
smileys	😳	flushed flushed face
smileys	🥺	face with pleading eyes pleading face
smileys	🥹	face holding back tears
smileys	😦	frowning frowning face with open mouth
smileys	😧	anguished anguished face
smileys	😨	fearful fearful face
smileys	😰	cold sweat face with open mouth and cold sweat
smileys	😥	disappointed but relieved face disappointed relieved
smileys	😢	cry crying face
smileys	😭	loudly crying face sob
smileys	😱	face screaming in fear scream
smileys	😖	confounded confounded face
smileys	😣	persevere persevering face
smileys	😞	disappointed disappointed face
smileys	😓	face with cold sweat sweat
smileys	😩	weary weary face
smileys	😫	tired face
smileys	🥱	yawning face
smileys	😤	face with look of triumph triumph
smileys	😡	pouting face rage
smileys	😠	angry angry face
smileys	🤬	face with symbols on mouth serious face with symbols covering mouth
smileys	😈	smiling face with horns smiling imp
smileys	👿	imp
smileys	💀	skull
smileys	☠️	skull and crossbones
smileys	💩	hankey pile of poo poop shit
smileys	🤡	clown face
smileys	👹	japanese ogre
smileys	👺	japanese goblin
smileys	👻	ghost
smileys	👽	alien extraterrestrial alien
smileys	👾	alien monster space invader
smileys	🤖	robot face
smileys	😺	smiley cat smiling cat face with open mouth
smileys	😸	grinning cat face with smiling eyes smile cat
smileys	😹	cat face with tears of joy joy cat
smileys	😻	heart eyes cat smiling cat face with heart-shaped eyes
smileys	😼	cat face with wry smile smirk cat
smileys	😽	kissing cat kissing cat face with closed eyes
smileys	🙀	scream cat weary cat face
smileys	😿	crying cat face
smileys	😾	pouting cat pouting cat face
smileys	🙈	see no evil see-no-evil monkey
smileys	🙉	hear no evil hear-no-evil monkey
smileys	🙊	speak no evil speak-no-evil monkey
smileys	💌	love letter
smileys	💘	cupid heart with arrow
smileys	💝	gift heart heart with ribbon
smileys	💖	sparkling heart
smileys	💗	growing heart heartpulse
smileys	💓	beating heart heartbeat
smileys	💞	revolving hearts
smileys	💕	two hearts
smileys	💟	heart decoration
smileys	❣️	heart exclamation heavy heart exclamation mark ornament
smileys	💔	broken heart
smileys	❤️‍🔥	heart on fire
smileys	❤️‍🩹	mending heart
smileys	❤️	heart heavy black heart
smileys	🩷	pink heart
smileys	🧡	orange heart
smileys	💛	yellow heart
smileys	💚	green heart
smileys	💙	blue heart
smileys	🩵	light blue heart
smileys	💜	purple heart
smileys	🤎	brown heart
smileys	🖤	black heart
smileys	🩶	grey heart
smileys	🤍	white heart
smileys	💋	kiss kiss mark
smileys	💯	100 hundred points symbol
smileys	💢	anger anger symbol
smileys	💥	boom collision collision symbol
smileys	💫	dizzy dizzy symbol
smileys	💦	splashing sweat symbol sweat drops
smileys	💨	dash dash symbol
smileys	🕳️	hole
smileys	💬	speech balloon
smileys	👁️‍🗨️	eye in speech bubble eye-in-speech-bubble
smileys	🗨️	left speech bubble
smileys	🗯️	right anger bubble
smileys	💭	thought balloon
smileys	💤	sleeping symbol zzz
people	👋	wave waving hand sign
people	🤚	raised back of hand
people	🖐️	hand with fingers splayed raised hand with fingers splayed
people	✋	hand raised hand
people	🖖	raised hand with part between middle and ring fingers spock-hand
people	🫱	rightwards hand
people	🫲	leftwards hand
people	🫳	palm down hand
people	🫴	palm up hand
people	🫷	leftwards pushing hand
people	🫸	rightwards pushing hand
people	👌	ok hand ok hand sign
people	🤌	pinched fingers
people	🤏	pinching hand
people	✌️	v victory hand
people	🤞	crossed fingers hand with index and middle fingers crossed
people	🫰	hand with index finger and thumb crossed
people	🤟	i love you hand sign
people	🤘	sign of the horns the horns
people	🤙	call me hand
people	👈	point left white left pointing backhand index
people	👉	point right white right pointing backhand index
people	👆	point up 2 white up pointing backhand index
people	🖕	middle finger reversed hand with middle finger extended
people	👇	point down white down pointing backhand index
people	☝️	point up white up pointing index
people	🫵	index pointing at the viewer
people	👍	+1 thumbs up sign thumbsup
people	👎	-1 thumbs down sign thumbsdown
people	✊	fist raised fist
people	👊	facepunch fisted hand sign punch
people	🤛	left-facing fist
people	🤜	right-facing fist
people	👏	clap clapping hands sign
people	🙌	person raising both hands in celebration raised hands
people	🫶	heart hands
people	👐	open hands open hands sign
people	🤲	palms up together
people	🤝	handshake
people	🙏	person with folded hands pray
people	✍️	writing hand
people	💅	nail care nail polish
people	🤳	selfie
people	💪	flexed biceps muscle
people	🦾	mechanical arm
people	🦿	mechanical leg
people	🦵	leg
people	🦶	foot
people	👂	ear
people	🦻	ear with hearing aid
people	👃	nose
people	🧠	brain
people	🫀	anatomical heart
people	🫁	lungs
people	🦷	tooth
people	🦴	bone
people	👀	eyes
people	👁️	eye
people	👅	tongue
people	👄	lips mouth
people	🫦	biting lip
people	👶	baby
people	🧒	child
people	👦	boy
people	👧	girl
people	🧑	adult
people	👱	person with blond hair
people	👨	man
people	🧔	bearded person
people	🧔‍♂️	man with beard man: beard
people	🧔‍♀️	woman with beard woman: beard
people	👨‍🦰	man: red hair red haired man
people	👨‍🦱	curly haired man man: curly hair
people	👨‍🦳	man: white hair white haired man
people	👨‍🦲	bald man man: bald
people	👩	woman
people	👩‍🦰	red haired woman woman: red hair
people	🧑‍🦰	person: red hair red haired person
people	👩‍🦱	curly haired woman woman: curly hair
people	🧑‍🦱	curly haired person person: curly hair
people	👩‍🦳	white haired woman woman: white hair
people	🧑‍🦳	person: white hair white haired person
people	👩‍🦲	bald woman woman: bald
people	🧑‍🦲	bald person person: bald
people	👱‍♀️	blond-haired-woman woman: blond hair
people	👱‍♂️	blond-haired-man man: blond hair
people	🧓	older adult
people	👴	older man
people	👵	older woman
people	🙍	person frowning
people	🙍‍♂️	man frowning man-frowning
people	🙍‍♀️	woman frowning woman-frowning
people	🙎	person with pouting face
people	🙎‍♂️	man pouting man-pouting
people	🙎‍♀️	woman pouting woman-pouting
people	🙅	face with no good gesture no good
people	🙅‍♂️	man gesturing no man-gesturing-no
people	🙅‍♀️	woman gesturing no woman-gesturing-no
people	🙆	face with ok gesture ok woman
people	🙆‍♂️	man gesturing ok man-gesturing-ok
people	🙆‍♀️	woman gesturing ok woman-gesturing-ok
people	💁	information desk person
people	💁‍♂️	man tipping hand man-tipping-hand
people	💁‍♀️	woman tipping hand woman-tipping-hand
people	🙋	happy person raising one hand raising hand
people	🙋‍♂️	man raising hand man-raising-hand
people	🙋‍♀️	woman raising hand woman-raising-hand
people	🧏	deaf person
people	🧏‍♂️	deaf man
people	🧏‍♀️	deaf woman
people	🙇	bow person bowing deeply
people	🙇‍♂️	man bowing man-bowing
people	🙇‍♀️	woman bowing woman-bowing
people	🤦	face palm
people	🤦‍♂️	man facepalming man-facepalming
people	🤦‍♀️	woman facepalming woman-facepalming
people	🤷	shrug
people	🤷‍♂️	man shrugging man-shrugging
people	🤷‍♀️	woman shrugging woman-shrugging
people	🧑‍⚕️	health worker
people	👨‍⚕️	male-doctor man health worker
people	👩‍⚕️	female-doctor woman health worker
people	🧑‍🎓	student
people	👨‍🎓	male-student man student
people	👩‍🎓	female-student woman student
people	🧑‍🏫	teacher
people	👨‍🏫	male-teacher man teacher
people	👩‍🏫	female-teacher woman teacher
people	🧑‍⚖️	judge
people	👨‍⚖️	male-judge man judge
people	👩‍⚖️	female-judge woman judge
people	🧑‍🌾	farmer
people	👨‍🌾	male-farmer man farmer
people	👩‍🌾	female-farmer woman farmer
people	🧑‍🍳	cook
people	👨‍🍳	male-cook man cook
people	👩‍🍳	female-cook woman cook
people	🧑‍🔧	mechanic
people	👨‍🔧	male-mechanic man mechanic
people	👩‍🔧	female-mechanic woman mechanic
people	🧑‍🏭	factory worker
people	👨‍🏭	male-factory-worker man factory worker
people	👩‍🏭	female-factory-worker woman factory worker
people	🧑‍💼	office worker
people	👨‍💼	male-office-worker man office worker
people	👩‍💼	female-office-worker woman office worker
people	🧑‍🔬	scientist
people	👨‍🔬	male-scientist man scientist
people	👩‍🔬	female-scientist woman scientist
people	🧑‍💻	technologist
people	👨‍💻	male-technologist man technologist
people	👩‍💻	female-technologist woman technologist
people	🧑‍🎤	singer
people	👨‍🎤	male-singer man singer
people	👩‍🎤	female-singer woman singer
people	🧑‍🎨	artist
people	👨‍🎨	male-artist man artist
people	👩‍🎨	female-artist woman artist
people	🧑‍✈️	pilot
people	👨‍✈️	male-pilot man pilot
people	👩‍✈️	female-pilot woman pilot
people	🧑‍🚀	astronaut
people	👨‍🚀	male-astronaut man astronaut
people	👩‍🚀	female-astronaut woman astronaut
people	🧑‍🚒	firefighter
people	👨‍🚒	male-firefighter man firefighter
people	👩‍🚒	female-firefighter woman firefighter
people	👮	cop police officer
people	👮‍♂️	male-police-officer man police officer
people	👮‍♀️	female-police-officer woman police officer
people	🕵️	detective sleuth or spy
people	🕵️‍♂️	male-detective man detective
people	🕵️‍♀️	female-detective woman detective
people	💂	guardsman
people	💂‍♂️	male-guard man guard
people	💂‍♀️	female-guard woman guard
people	🥷	ninja
people	👷	construction worker
people	👷‍♂️	male-construction-worker man construction worker
people	👷‍♀️	female-construction-worker woman construction worker
people	🫅	person with crown
people	🤴	prince
people	👸	princess
people	👳	man with turban
people	👳‍♂️	man wearing turban man-wearing-turban
people	👳‍♀️	woman wearing turban woman-wearing-turban
people	👲	man with gua pi mao
people	🧕	person with headscarf
people	🤵	man in tuxedo person in tuxedo
people	🤵‍♂️	man in tuxedo
people	🤵‍♀️	woman in tuxedo
people	👰	bride with veil
people	👰‍♂️	man with veil
people	👰‍♀️	woman with veil
people	🤰	pregnant woman
people	🫃	pregnant man
people	🫄	pregnant person
people	🤱	breast-feeding
people	👩‍🍼	woman feeding baby
people	👨‍🍼	man feeding baby
people	🧑‍🍼	person feeding baby
people	👼	angel baby angel
people	🎅	father christmas santa
people	🤶	mother christmas mrs claus
people	🧑‍🎄	mx claus
people	🦸	superhero
people	🦸‍♂️	male superhero man superhero
people	🦸‍♀️	female superhero woman superhero
people	🦹	supervillain
people	🦹‍♂️	male supervillain man supervillain
people	🦹‍♀️	female supervillain woman supervillain
people	🧙	mage
people	🧙‍♂️	male mage man mage
people	🧙‍♀️	female mage woman mage
people	🧚	fairy
people	🧚‍♂️	male fairy man fairy
people	🧚‍♀️	female fairy woman fairy
people	🧛	vampire
people	🧛‍♂️	male vampire man vampire
people	🧛‍♀️	female vampire woman vampire
people	🧜	merperson
people	🧜‍♂️	merman
people	🧜‍♀️	mermaid
people	🧝	elf
people	🧝‍♂️	male elf man elf
people	🧝‍♀️	female elf woman elf
people	🧞	genie
people	🧞‍♂️	male genie man genie
people	🧞‍♀️	female genie woman genie
people	🧟	zombie
people	🧟‍♂️	male zombie man zombie
people	🧟‍♀️	female zombie woman zombie
people	🧌	troll
people	💆	face massage massage
people	💆‍♂️	man getting massage man-getting-massage
people	💆‍♀️	woman getting massage woman-getting-massage
people	💇	haircut
people	💇‍♂️	man getting haircut man-getting-haircut
people	💇‍♀️	woman getting haircut woman-getting-haircut
people	🚶	pedestrian walking
people	🚶‍♂️	man walking man-walking
people	🚶‍♀️	woman walking woman-walking
people	🧍	standing person
people	🧍‍♂️	man standing
people	🧍‍♀️	woman standing
people	🧎	kneeling person
people	🧎‍♂️	man kneeling
people	🧎‍♀️	woman kneeling
people	🧑‍🦯	person with probing cane person with white cane
people	👨‍🦯	man with probing cane man with white cane
people	👩‍🦯	woman with probing cane woman with white cane
people	🧑‍🦼	person in motorized wheelchair
people	👨‍🦼	man in motorized wheelchair
people	👩‍🦼	woman in motorized wheelchair
people	🧑‍🦽	person in manual wheelchair
people	👨‍🦽	man in manual wheelchair
people	👩‍🦽	woman in manual wheelchair
people	🏃	runner running
people	🏃‍♂️	man running man-running
people	🏃‍♀️	woman running woman-running
people	💃	dancer
people	🕺	man dancing
people	🕴️	man in business suit levitating person in suit levitating
people	👯	dancers woman with bunny ears
people	👯‍♂️	man-with-bunny-ears-partying men with bunny ears men-with-bunny-ears-partying
people	👯‍♀️	woman-with-bunny-ears-partying women with bunny ears women-with-bunny-ears-partying
people	🧖	person in steamy room
people	🧖‍♂️	man in steamy room
people	🧖‍♀️	woman in steamy room
people	🧗	person climbing
people	🧗‍♂️	man climbing
people	🧗‍♀️	woman climbing
people	🤺	fencer
people	🏇	horse racing
people	⛷️	skier
people	🏂	snowboarder
people	🏌️	golfer person golfing
people	🏌️‍♂️	man golfing man-golfing
people	🏌️‍♀️	woman golfing woman-golfing
people	🏄	surfer
people	🏄‍♂️	man surfing man-surfing
people	🏄‍♀️	woman surfing woman-surfing
people	🚣	rowboat
people	🚣‍♂️	man rowing boat man-rowing-boat
people	🚣‍♀️	woman rowing boat woman-rowing-boat
people	🏊	swimmer
people	🏊‍♂️	man swimming man-swimming
people	🏊‍♀️	woman swimming woman-swimming
people	⛹️	person bouncing ball person with ball
people	⛹️‍♂️	man bouncing ball man-bouncing-ball
people	⛹️‍♀️	woman bouncing ball woman-bouncing-ball
people	🏋️	person lifting weights weight lifter
people	🏋️‍♂️	man lifting weights man-lifting-weights
people	🏋️‍♀️	woman lifting weights woman-lifting-weights
people	🚴	bicyclist
people	🚴‍♂️	man biking man-biking
people	🚴‍♀️	woman biking woman-biking
people	🚵	mountain bicyclist
people	🚵‍♂️	man mountain biking man-mountain-biking
people	🚵‍♀️	woman mountain biking woman-mountain-biking
people	🤸	person doing cartwheel
people	🤸‍♂️	man cartwheeling man-cartwheeling
people	🤸‍♀️	woman cartwheeling woman-cartwheeling
people	🤼	wrestlers
people	🤼‍♂️	man-wrestling men wrestling
people	🤼‍♀️	woman-wrestling women wrestling
people	🤽	water polo
people	🤽‍♂️	man playing water polo man-playing-water-polo
people	🤽‍♀️	woman playing water polo woman-playing-water-polo
people	🤾	handball
people	🤾‍♂️	man playing handball man-playing-handball
people	🤾‍♀️	woman playing handball woman-playing-handball
people	🤹	juggling
people	🤹‍♂️	man juggling man-juggling
people	🤹‍♀️	woman juggling woman-juggling
people	🧘	person in lotus position
people	🧘‍♂️	man in lotus position
people	🧘‍♀️	woman in lotus position
people	🛀	bath
people	🛌	sleeping accommodation
people	🧑‍🤝‍🧑	people holding hands
people	👭	two women holding hands women holding hands
people	👫	couple man and woman holding hands woman and man holding hands
people	👬	men holding hands two men holding hands
people	💏	couplekiss kiss
people	👩‍❤️‍💋‍👨	kiss: woman, man woman-kiss-man
people	👨‍❤️‍💋‍👨	kiss: man, man man-kiss-man
people	👩‍❤️‍💋‍👩	kiss: woman, woman woman-kiss-woman
people	💑	couple with heart
people	👩‍❤️‍👨	couple with heart: woman, man woman-heart-man
people	👨‍❤️‍👨	couple with heart: man, man man-heart-man
people	👩‍❤️‍👩	couple with heart: woman, woman woman-heart-woman
people	👨‍👩‍👦	family: man, woman, boy man-woman-boy
people	👨‍👩‍👧	family: man, woman, girl man-woman-girl
people	👨‍👩‍👧‍👦	family: man, woman, girl, boy man-woman-girl-boy
people	👨‍👩‍👦‍👦	family: man, woman, boy, boy man-woman-boy-boy
people	👨‍👩‍👧‍👧	family: man, woman, girl, girl man-woman-girl-girl
people	👨‍👨‍👦	family: man, man, boy man-man-boy
people	👨‍👨‍👧	family: man, man, girl man-man-girl
people	👨‍👨‍👧‍👦	family: man, man, girl, boy man-man-girl-boy
people	👨‍👨‍👦‍👦	family: man, man, boy, boy man-man-boy-boy
people	👨‍👨‍👧‍👧	family: man, man, girl, girl man-man-girl-girl
people	👩‍👩‍👦	family: woman, woman, boy woman-woman-boy
people	👩‍👩‍👧	family: woman, woman, girl woman-woman-girl
people	👩‍👩‍👧‍👦	family: woman, woman, girl, boy woman-woman-girl-boy
people	👩‍👩‍👦‍👦	family: woman, woman, boy, boy woman-woman-boy-boy
people	👩‍👩‍👧‍👧	family: woman, woman, girl, girl woman-woman-girl-girl
people	👨‍👦	family: man, boy man-boy
people	👨‍👦‍👦	family: man, boy, boy man-boy-boy
people	👨‍👧	family: man, girl man-girl
people	👨‍👧‍👦	family: man, girl, boy man-girl-boy
people	👨‍👧‍👧	family: man, girl, girl man-girl-girl
people	👩‍👦	family: woman, boy woman-boy
people	👩‍👦‍👦	family: woman, boy, boy woman-boy-boy
people	👩‍👧	family: woman, girl woman-girl
people	👩‍👧‍👦	family: woman, girl, boy woman-girl-boy
people	👩‍👧‍👧	family: woman, girl, girl woman-girl-girl
people	🗣️	speaking head speaking head in silhouette
people	👤	bust in silhouette
people	👥	busts in silhouette
people	🫂	people hugging
people	👪	family
people	👣	footprints
nature	🐵	monkey face
nature	🐒	monkey
nature	🦍	gorilla
nature	🦧	orangutan
nature	🐶	dog dog face
nature	🐕	dog dog2
nature	🦮	guide dog
nature	🐕‍🦺	service dog
nature	🐩	poodle
nature	🐺	wolf wolf face
nature	🦊	fox face
nature	🦝	raccoon
nature	🐱	cat cat face
nature	🐈	cat cat2
nature	🐈‍⬛	black cat
nature	🦁	lion face
nature	🐯	tiger tiger face
nature	🐅	tiger tiger2
nature	🐆	leopard
nature	🐴	horse horse face
nature	🫎	moose
nature	🫏	donkey
nature	🐎	horse racehorse
nature	🦄	unicorn face
nature	🦓	zebra face
nature	🦌	deer
nature	🦬	bison
nature	🐮	cow cow face
nature	🐂	ox
nature	🐃	water buffalo
nature	🐄	cow cow2
nature	🐷	pig pig face
nature	🐖	pig pig2
nature	🐗	boar
nature	🐽	pig nose
nature	🐏	ram
nature	🐑	sheep
nature	🐐	goat
nature	🐪	dromedary camel
nature	🐫	bactrian camel camel
nature	🦙	llama
nature	🦒	giraffe face
nature	🐘	elephant
nature	🦣	mammoth
nature	🦏	rhinoceros
nature	🦛	hippopotamus
nature	🐭	mouse mouse face
nature	🐁	mouse mouse2
nature	🐀	rat
nature	🐹	hamster hamster face
nature	🐰	rabbit rabbit face
nature	🐇	rabbit rabbit2
nature	🐿️	chipmunk
nature	🦫	beaver
nature	🦔	hedgehog
nature	🦇	bat
nature	🐻	bear bear face
nature	🐻‍❄️	polar bear
nature	🐨	koala
nature	🐼	panda face
nature	🦥	sloth
nature	🦦	otter
nature	🦨	skunk
nature	🦘	kangaroo
nature	🦡	badger
nature	🐾	feet paw prints
nature	🦃	turkey
nature	🐔	chicken
nature	🐓	rooster
nature	🐣	hatching chick
nature	🐤	baby chick
nature	🐥	front-facing baby chick hatched chick
nature	🐦	bird
nature	🐧	penguin
nature	🕊️	dove dove of peace
nature	🦅	eagle
nature	🦆	duck
nature	🦢	swan
nature	🦉	owl
nature	🦤	dodo
nature	🪶	feather
nature	🦩	flamingo
nature	🦚	peacock
nature	🦜	parrot
nature	🪽	wing
nature	🐦‍⬛	black bird
nature	🪿	goose
nature	🐸	frog frog face
nature	🐊	crocodile
nature	🐢	turtle
nature	🦎	lizard
nature	🐍	snake
nature	🐲	dragon face
nature	🐉	dragon
nature	🦕	sauropod
nature	🦖	t-rex
nature	🐳	spouting whale whale
nature	🐋	whale whale2
nature	🐬	dolphin flipper
nature	🦭	seal
nature	🐟	fish
nature	🐠	tropical fish
nature	🐡	blowfish
nature	🦈	shark
nature	🐙	octopus
nature	🐚	shell spiral shell
nature	🪸	coral
nature	🪼	jellyfish
nature	🐌	snail
nature	🦋	butterfly
nature	🐛	bug
nature	🐜	ant
nature	🐝	bee honeybee
nature	🪲	beetle
nature	🐞	lady beetle ladybug
nature	🦗	cricket
nature	🪳	cockroach
nature	🕷️	spider
nature	🕸️	spider web
nature	🦂	scorpion
nature	🦟	mosquito
nature	🪰	fly
nature	🪱	worm
nature	🦠	microbe
nature	💐	bouquet
nature	🌸	cherry blossom
nature	💮	white flower
nature	🪷	lotus
nature	🏵️	rosette
nature	🌹	rose
nature	🥀	wilted flower
nature	🌺	hibiscus
nature	🌻	sunflower
nature	🌼	blossom
nature	🌷	tulip
nature	🪻	hyacinth
nature	🌱	seedling
nature	🪴	potted plant
nature	🌲	evergreen tree
nature	🌳	deciduous tree
nature	🌴	palm tree
nature	🌵	cactus
nature	🌾	ear of rice
nature	🌿	herb
nature	☘️	shamrock
nature	🍀	four leaf clover
nature	🍁	maple leaf
nature	🍂	fallen leaf
nature	🍃	leaf fluttering in wind leaves
nature	🪹	empty nest
nature	🪺	nest with eggs
nature	🍄	mushroom
food	🍇	grapes
food	🍈	melon
food	🍉	watermelon
food	🍊	tangerine
food	🍋	lemon
food	🍌	banana
food	🍍	pineapple
food	🥭	mango
food	🍎	apple red apple
food	🍏	green apple
food	🍐	pear
food	🍑	peach
food	🍒	cherries
food	🍓	strawberry
food	🫐	blueberries
food	🥝	kiwifruit
food	🍅	tomato
food	🫒	olive
food	🥥	coconut
food	🥑	avocado
food	🍆	aubergine eggplant
food	🥔	potato
food	🥕	carrot
food	🌽	corn ear of maize
food	🌶️	hot pepper
food	🫑	bell pepper
food	🥒	cucumber
food	🥬	leafy green
food	🥦	broccoli
food	🧄	garlic
food	🧅	onion
food	🥜	peanuts
food	🫘	beans
food	🌰	chestnut
food	🫚	ginger root
food	🫛	pea pod
food	🍞	bread
food	🥐	croissant
food	🥖	baguette bread
food	🫓	flatbread
food	🥨	pretzel
food	🥯	bagel
food	🥞	pancakes
food	🧇	waffle
food	🧀	cheese wedge
food	🍖	meat on bone
food	🍗	poultry leg
food	🥩	cut of meat
food	🥓	bacon
food	🍔	hamburger
food	🍟	french fries fries
food	🍕	pizza slice of pizza
food	🌭	hot dog hotdog
food	🥪	sandwich
food	🌮	taco
food	🌯	burrito
food	🫔	tamale
food	🥙	stuffed flatbread
food	🧆	falafel
food	🥚	egg
food	🍳	cooking fried egg
food	🥘	shallow pan of food
food	🍲	pot of food stew
food	🫕	fondue
food	🥣	bowl with spoon
food	🥗	green salad
food	🍿	popcorn
food	🧈	butter
food	🧂	salt salt shaker
food	🥫	canned food
food	🍱	bento bento box
food	🍘	rice cracker
food	🍙	rice ball
food	🍚	cooked rice rice
food	🍛	curry curry and rice
food	🍜	ramen steaming bowl
food	🍝	spaghetti
food	🍠	roasted sweet potato sweet potato
food	🍢	oden
food	🍣	sushi
food	🍤	fried shrimp
food	🍥	fish cake fish cake with swirl design
food	🥮	moon cake
food	🍡	dango
food	🥟	dumpling
food	🥠	fortune cookie
food	🥡	takeout box
food	🦀	crab
food	🦞	lobster
food	🦐	shrimp
food	🦑	squid
food	🦪	oyster
food	🍦	icecream soft ice cream
food	🍧	shaved ice
food	🍨	ice cream
food	🍩	doughnut
food	🍪	cookie
food	🎂	birthday birthday cake
food	🍰	cake shortcake
food	🧁	cupcake
food	🥧	pie
food	🍫	chocolate bar
food	🍬	candy
food	🍭	lollipop
food	🍮	custard
food	🍯	honey pot
food	🍼	baby bottle
food	🥛	glass of milk
food	☕	coffee hot beverage
food	🫖	teapot
food	🍵	tea teacup without handle
food	🍶	sake sake bottle and cup
food	🍾	bottle with popping cork champagne
food	🍷	wine glass
food	🍸	cocktail cocktail glass
food	🍹	tropical drink
food	🍺	beer beer mug
food	🍻	beers clinking beer mugs
food	🥂	clinking glasses
food	🥃	tumbler glass
food	🫗	pouring liquid
food	🥤	cup with straw
food	🧋	bubble tea
food	🧃	beverage box
food	🧉	mate drink
food	🧊	ice cube
food	🥢	chopsticks
food	🍽️	fork and knife with plate knife fork plate
food	🍴	fork and knife
food	🥄	spoon
food	🔪	hocho knife
food	🫙	jar
food	🏺	amphora
travel	🌍	earth africa earth globe europe-africa
travel	🌎	earth americas earth globe americas
travel	🌏	earth asia earth globe asia-australia
travel	🌐	globe with meridians
travel	🗺️	world map
travel	🗾	japan silhouette of japan
travel	🧭	compass
travel	🏔️	snow capped mountain snow-capped mountain
travel	⛰️	mountain
travel	🌋	volcano
travel	🗻	mount fuji
travel	🏕️	camping
travel	🏖️	beach with umbrella
travel	🏜️	desert
travel	🏝️	desert island
travel	🏞️	national park
travel	🏟️	stadium
travel	🏛️	classical building
travel	🏗️	building construction
travel	🧱	brick bricks
travel	🪨	rock
travel	🪵	wood
travel	🛖	hut
travel	🏘️	house buildings houses
travel	🏚️	derelict house derelict house building
travel	🏠	house house building
travel	🏡	house with garden
travel	🏢	office office building
travel	🏣	japanese post office post office
travel	🏤	european post office
travel	🏥	hospital
travel	🏦	bank
travel	🏨	hotel
travel	🏩	love hotel
travel	🏪	convenience store
travel	🏫	school
travel	🏬	department store
travel	🏭	factory
travel	🏯	japanese castle
travel	🏰	european castle
travel	💒	wedding
travel	🗼	tokyo tower
travel	🗽	statue of liberty
travel	⛪	church
travel	🕌	mosque
travel	🛕	hindu temple
travel	🕍	synagogue
travel	⛩️	shinto shrine
travel	🕋	kaaba
travel	⛲	fountain
travel	⛺	tent
travel	🌁	foggy
travel	🌃	night with stars
travel	🏙️	cityscape
travel	🌄	sunrise over mountains
travel	🌅	sunrise
travel	🌆	city sunset cityscape at dusk
travel	🌇	city sunrise sunset over buildings
travel	🌉	bridge at night
travel	♨️	hot springs hotsprings
travel	🎠	carousel horse
travel	🛝	playground slide
travel	🎡	ferris wheel
travel	🎢	roller coaster
travel	💈	barber barber pole
travel	🎪	circus tent
travel	🚂	steam locomotive
travel	🚃	railway car
travel	🚄	bullettrain side high-speed train
travel	🚅	bullettrain front high-speed train with bullet nose
travel	🚆	train train2
travel	🚇	metro
travel	🚈	light rail
travel	🚉	station
travel	🚊	tram
travel	🚝	monorail
travel	🚞	mountain railway
travel	🚋	train tram car
travel	🚌	bus
travel	🚍	oncoming bus
travel	🚎	trolleybus
travel	🚐	minibus
travel	🚑	ambulance
travel	🚒	fire engine
travel	🚓	police car
travel	🚔	oncoming police car
travel	🚕	taxi
travel	🚖	oncoming taxi
travel	🚗	automobile car red car
travel	🚘	oncoming automobile
travel	🚙	blue car recreational vehicle
travel	🛻	pickup truck
travel	🚚	delivery truck truck
travel	🚛	articulated lorry
travel	🚜	tractor
travel	🏎️	racing car
travel	🏍️	motorcycle racing motorcycle
travel	🛵	motor scooter
travel	🦽	manual wheelchair
travel	🦼	motorized wheelchair
travel	🛺	auto rickshaw
travel	🚲	bicycle bike
travel	🛴	scooter
travel	🛹	skateboard
travel	🛼	roller skate
travel	🚏	bus stop busstop
travel	🛣️	motorway
travel	🛤️	railway track
travel	🛢️	oil drum
travel	⛽	fuel pump fuelpump
travel	🛞	wheel
travel	🚨	police cars revolving light rotating light
travel	🚥	horizontal traffic light traffic light
travel	🚦	vertical traffic light
travel	🛑	octagonal sign
travel	🚧	construction construction sign
travel	⚓	anchor
travel	🛟	ring buoy
travel	⛵	boat sailboat
travel	🛶	canoe
travel	🚤	speedboat
travel	🛳️	passenger ship
travel	⛴️	ferry
travel	🛥️	motor boat
travel	🚢	ship
travel	✈️	airplane
travel	🛩️	small airplane
travel	🛫	airplane departure
travel	🛬	airplane arriving
travel	🪂	parachute
travel	💺	seat
travel	🚁	helicopter
travel	🚟	suspension railway
travel	🚠	mountain cableway
travel	🚡	aerial tramway
travel	🛰️	satellite
travel	🚀	rocket
travel	🛸	flying saucer
travel	🛎️	bellhop bell
travel	🧳	luggage
travel	⌛	hourglass
travel	⏳	hourglass flowing sand hourglass with flowing sand
travel	⌚	watch
travel	⏰	alarm clock
travel	⏱️	stopwatch
travel	⏲️	timer clock
travel	🕰️	mantelpiece clock
travel	🕛	clock face twelve oclock clock12
travel	🕧	clock face twelve-thirty clock1230
travel	🕐	clock face one oclock clock1
travel	🕜	clock face one-thirty clock130
travel	🕑	clock face two oclock clock2
travel	🕝	clock face two-thirty clock230
travel	🕒	clock face three oclock clock3
travel	🕞	clock face three-thirty clock330
travel	🕓	clock face four oclock clock4
travel	🕟	clock face four-thirty clock430
travel	🕔	clock face five oclock clock5
travel	🕠	clock face five-thirty clock530
travel	🕕	clock face six oclock clock6
travel	🕡	clock face six-thirty clock630
travel	🕖	clock face seven oclock clock7
travel	🕢	clock face seven-thirty clock730
travel	🕗	clock face eight oclock clock8
travel	🕣	clock face eight-thirty clock830
travel	🕘	clock face nine oclock clock9
travel	🕤	clock face nine-thirty clock930
travel	🕙	clock face ten oclock clock10
travel	🕥	clock face ten-thirty clock1030
travel	🕚	clock face eleven oclock clock11
travel	🕦	clock face eleven-thirty clock1130
travel	🌑	new moon new moon symbol
travel	🌒	waxing crescent moon waxing crescent moon symbol
travel	🌓	first quarter moon first quarter moon symbol
travel	🌔	moon waxing gibbous moon waxing gibbous moon symbol
travel	🌕	full moon full moon symbol
travel	🌖	waning gibbous moon waning gibbous moon symbol
travel	🌗	last quarter moon last quarter moon symbol
travel	🌘	waning crescent moon waning crescent moon symbol
travel	🌙	crescent moon
travel	🌚	new moon with face
travel	🌛	first quarter moon with face
travel	🌜	last quarter moon with face
travel	🌡️	thermometer
travel	☀️	black sun with rays sunny
travel	🌝	full moon with face
travel	🌞	sun with face
travel	🪐	ringed planet
travel	⭐	star white medium star
travel	🌟	glowing star star2
travel	🌠	shooting star stars
travel	🌌	milky way
travel	☁️	cloud
travel	⛅	partly sunny sun behind cloud
travel	⛈️	cloud with lightning and rain thunder cloud and rain
travel	🌤️	mostly sunny sun behind small cloud sun small cloud
travel	🌥️	barely sunny sun behind cloud sun behind large cloud
travel	🌦️	partly sunny rain sun behind rain cloud
travel	🌧️	cloud with rain rain cloud
travel	🌨️	cloud with snow snow cloud
travel	🌩️	cloud with lightning lightning lightning cloud
travel	🌪️	tornado tornado cloud
travel	🌫️	fog
travel	🌬️	wind blowing face wind face
travel	🌀	cyclone
travel	🌈	rainbow
travel	🌂	closed umbrella
travel	☂️	umbrella
travel	☔	umbrella with rain drops
travel	⛱️	umbrella on ground
travel	⚡	high voltage sign zap
travel	❄️	snowflake
travel	☃️	snowman
travel	⛄	snowman without snow
travel	☄️	comet
travel	🔥	fire
travel	💧	droplet
travel	🌊	ocean water wave
activities	🎃	jack o lantern jack-o-lantern
activities	🎄	christmas tree
activities	🎆	fireworks
activities	🎇	firework sparkler sparkler
activities	🧨	firecracker
activities	✨	sparkles
activities	🎈	balloon
activities	🎉	party popper tada
activities	🎊	confetti ball
activities	🎋	tanabata tree
activities	🎍	bamboo pine decoration
activities	🎎	dolls japanese dolls
activities	🎏	carp streamer flags
activities	🎐	wind chime
activities	🎑	moon viewing ceremony rice scene
activities	🧧	red envelope red gift envelope
activities	🎀	ribbon
activities	🎁	gift wrapped present
activities	🎗️	reminder ribbon
activities	🎟️	admission tickets
activities	🎫	ticket
activities	🎖️	medal military medal
activities	🏆	trophy
activities	🏅	sports medal
activities	🥇	first place medal
activities	🥈	second place medal
activities	🥉	third place medal
activities	⚽	soccer soccer ball
activities	⚾	baseball
activities	🥎	softball
activities	🏀	basketball basketball and hoop
activities	🏐	volleyball
activities	🏈	american football football
activities	🏉	rugby football
activities	🎾	tennis tennis racquet and ball
activities	🥏	flying disc
activities	🎳	bowling
activities	🏏	cricket bat and ball
activities	🏑	field hockey stick and ball
activities	🏒	ice hockey stick and puck
activities	🥍	lacrosse lacrosse stick and ball
activities	🏓	table tennis paddle and ball
activities	🏸	badminton racquet and shuttlecock
activities	🥊	boxing glove
activities	🥋	martial arts uniform
activities	🥅	goal net
activities	⛳	flag in hole golf
activities	⛸️	ice skate
activities	🎣	fishing pole and fish
activities	🤿	diving mask
activities	🎽	running shirt with sash
activities	🎿	ski ski and ski boot
activities	🛷	sled
activities	🥌	curling stone
activities	🎯	dart direct hit
activities	🪀	yo-yo
activities	🪁	kite
activities	🔫	gun pistol
activities	🎱	8ball billiards
activities	🔮	crystal ball
activities	🪄	magic wand
activities	🎮	video game
activities	🕹️	joystick
activities	🎰	slot machine
activities	🎲	game die
activities	🧩	jigsaw jigsaw puzzle piece
activities	🧸	teddy bear
activities	🪅	pinata
activities	🪩	mirror ball
activities	🪆	nesting dolls
activities	♠️	black spade suit spades
activities	♥️	black heart suit hearts
activities	♦️	black diamond suit diamonds
activities	♣️	black club suit clubs
activities	♟️	chess pawn
activities	🃏	black joker playing card black joker
activities	🀄	mahjong mahjong tile red dragon
activities	🎴	flower playing cards
activities	🎭	performing arts
activities	🖼️	frame with picture framed picture
activities	🎨	art artist palette
activities	🧵	spool of thread thread
activities	🪡	sewing needle
activities	🧶	ball of yarn yarn
activities	🪢	knot
objects	👓	eyeglasses
objects	🕶️	dark sunglasses sunglasses
objects	🥽	goggles
objects	🥼	lab coat
objects	🦺	safety vest
objects	👔	necktie
objects	👕	shirt t-shirt tshirt
objects	👖	jeans
objects	🧣	scarf
objects	🧤	gloves
objects	🧥	coat
objects	🧦	socks
objects	👗	dress
objects	👘	kimono
objects	🥻	sari
objects	🩱	one-piece swimsuit
objects	🩲	briefs
objects	🩳	shorts
objects	👙	bikini
objects	👚	womans clothes
objects	🪭	folding hand fan
objects	👛	purse
objects	👜	handbag
objects	👝	pouch
objects	🛍️	shopping bags
objects	🎒	school satchel
objects	🩴	thong sandal
objects	👞	mans shoe shoe
objects	👟	athletic shoe
objects	🥾	hiking boot
objects	🥿	flat shoe womans flat shoe
objects	👠	high heel high-heeled shoe
objects	👡	sandal womans sandal
objects	🩰	ballet shoes
objects	👢	boot womans boots
objects	🪮	hair pick
objects	👑	crown
objects	👒	womans hat
objects	🎩	top hat tophat
objects	🎓	graduation cap mortar board
objects	🧢	billed cap
objects	🪖	military helmet
objects	⛑️	helmet with white cross rescue worker’s helmet
objects	📿	prayer beads
objects	💄	lipstick
objects	💍	ring
objects	💎	gem gem stone
objects	🔇	mute speaker with cancellation stroke
objects	🔈	speaker
objects	🔉	sound speaker with one sound wave
objects	🔊	loud sound speaker with three sound waves
objects	📢	loudspeaker public address loudspeaker
objects	📣	cheering megaphone mega
objects	📯	postal horn
objects	🔔	bell
objects	🔕	bell with cancellation stroke no bell
objects	🎼	musical score
objects	🎵	musical note
objects	🎶	multiple musical notes notes
objects	🎙️	studio microphone
objects	🎚️	level slider
objects	🎛️	control knobs
objects	🎤	microphone
objects	🎧	headphone headphones
objects	📻	radio
objects	🎷	saxophone
objects	🪗	accordion
objects	🎸	guitar
objects	🎹	musical keyboard
objects	🎺	trumpet
objects	🎻	violin
objects	🪕	banjo
objects	🥁	drum with drumsticks
objects	🪘	long drum
objects	🪇	maracas
objects	🪈	flute
objects	📱	iphone mobile phone
objects	📲	calling mobile phone with rightwards arrow at left
objects	☎️	black telephone phone telephone
objects	📞	telephone receiver
objects	📟	pager
objects	📠	fax fax machine
objects	🔋	battery
objects	🪫	low battery
objects	🔌	electric plug
objects	💻	computer personal computer
objects	🖥️	desktop computer
objects	🖨️	printer
objects	⌨️	keyboard
objects	🖱️	computer mouse three button mouse
objects	🖲️	trackball
objects	💽	minidisc
objects	💾	floppy disk
objects	💿	cd optical disc
objects	📀	dvd
objects	🧮	abacus
objects	🎥	movie camera
objects	🎞️	film frames
objects	📽️	film projector
objects	🎬	clapper clapper board
objects	📺	television tv
objects	📷	camera
objects	📸	camera with flash
objects	📹	video camera
objects	📼	vhs videocassette
objects	🔍	left-pointing magnifying glass mag
objects	🔎	mag right right-pointing magnifying glass
objects	🕯️	candle
objects	💡	bulb electric light bulb
objects	🔦	electric torch flashlight
objects	🏮	izakaya lantern lantern
objects	🪔	diya lamp
objects	📔	notebook with decorative cover
objects	📕	closed book
objects	📖	book open book
objects	📗	green book
objects	📘	blue book
objects	📙	orange book
objects	📚	books
objects	📓	notebook
objects	📒	ledger
objects	📃	page with curl
objects	📜	scroll
objects	📄	page facing up
objects	📰	newspaper
objects	🗞️	rolled up newspaper rolled-up newspaper
objects	📑	bookmark tabs
objects	🔖	bookmark
objects	🏷️	label
objects	💰	money bag moneybag
objects	🪙	coin
objects	💴	banknote with yen sign yen
objects	💵	banknote with dollar sign dollar
objects	💶	banknote with euro sign euro
objects	💷	banknote with pound sign pound
objects	💸	money with wings
objects	💳	credit card
objects	🧾	receipt
objects	💹	chart chart with upwards trend and yen sign
objects	✉️	email envelope
objects	📧	e-mail e-mail symbol
objects	📨	incoming envelope
objects	📩	envelope with arrow envelope with downwards arrow above
objects	📤	outbox tray
objects	📥	inbox tray
objects	📦	package
objects	📫	closed mailbox with raised flag mailbox
objects	📪	closed mailbox with lowered flag mailbox closed
objects	📬	mailbox with mail open mailbox with raised flag
objects	📭	mailbox with no mail open mailbox with lowered flag
objects	📮	postbox
objects	🗳️	ballot box with ballot
objects	✏️	pencil pencil2
objects	✒️	black nib
objects	🖋️	fountain pen lower left fountain pen
objects	🖊️	lower left ballpoint pen pen
objects	🖌️	lower left paintbrush paintbrush
objects	🖍️	crayon lower left crayon
objects	📝	memo pencil
objects	💼	briefcase
objects	📁	file folder
objects	📂	open file folder
objects	🗂️	card index dividers
objects	📅	calendar date
objects	📆	calendar tear-off calendar
objects	🗒️	spiral note pad spiral notepad
objects	🗓️	spiral calendar spiral calendar pad
objects	📇	card index
objects	📈	chart with upwards trend
objects	📉	chart with downwards trend
objects	📊	bar chart
objects	📋	clipboard
objects	📌	pushpin
objects	📍	round pushpin
objects	📎	paperclip
objects	🖇️	linked paperclips
objects	📏	straight ruler
objects	📐	triangular ruler
objects	✂️	black scissors scissors
objects	🗃️	card file box
objects	🗄️	file cabinet
objects	🗑️	wastebasket
objects	🔒	lock
objects	🔓	open lock unlock
objects	🔏	lock with ink pen
objects	🔐	closed lock with key
objects	🔑	key
objects	🗝️	old key
objects	🔨	hammer
objects	🪓	axe
objects	⛏️	pick
objects	⚒️	hammer and pick
objects	🛠️	hammer and wrench
objects	🗡️	dagger dagger knife
objects	⚔️	crossed swords
objects	💣	bomb
objects	🪃	boomerang
objects	🏹	bow and arrow
objects	🛡️	shield
objects	🪚	carpentry saw
objects	🔧	wrench
objects	🪛	screwdriver
objects	🔩	nut and bolt
objects	⚙️	gear
objects	🗜️	clamp compression
objects	⚖️	balance scale scales
objects	🦯	probing cane
objects	🔗	link link symbol
objects	⛓️	chains
objects	🪝	hook
objects	🧰	toolbox
objects	🧲	magnet
objects	🪜	ladder
objects	⚗️	alembic
objects	🧪	test tube
objects	🧫	petri dish
objects	🧬	dna dna double helix
objects	🔬	microscope
objects	🔭	telescope
objects	📡	satellite antenna
objects	💉	syringe
objects	🩸	drop of blood
objects	💊	pill
objects	🩹	adhesive bandage
objects	🩼	crutch
objects	🩺	stethoscope
objects	🩻	x-ray
objects	🚪	door
objects	🛗	elevator
objects	🪞	mirror
objects	🪟	window
objects	🛏️	bed
objects	🛋️	couch and lamp
objects	🪑	chair
objects	🚽	toilet
objects	🪠	plunger
objects	🚿	shower
objects	🛁	bathtub
objects	🪤	mouse trap
objects	🪒	razor
objects	🧴	lotion bottle
objects	🧷	safety pin
objects	🧹	broom
objects	🧺	basket
objects	🧻	roll of paper
objects	🪣	bucket
objects	🧼	bar of soap soap
objects	🫧	bubbles
objects	🪥	toothbrush
objects	🧽	sponge
objects	🧯	fire extinguisher
objects	🛒	shopping trolley
objects	🚬	smoking smoking symbol
objects	⚰️	coffin
objects	🪦	headstone
objects	⚱️	funeral urn
objects	🧿	nazar amulet
objects	🪬	hamsa
objects	🗿	moyai
objects	🪧	placard
objects	🪪	identification card
symbols	🏧	atm automated teller machine
symbols	🚮	put litter in its place put litter in its place symbol
symbols	🚰	potable water potable water symbol
symbols	♿	wheelchair wheelchair symbol
symbols	🚹	mens mens symbol
symbols	🚺	womens womens symbol
symbols	🚻	restroom
symbols	🚼	baby symbol
symbols	🚾	water closet wc
symbols	🛂	passport control
symbols	🛃	customs
symbols	🛄	baggage claim
symbols	🛅	left luggage
symbols	⚠️	warning warning sign
symbols	🚸	children crossing
symbols	⛔	no entry
symbols	🚫	no entry sign
symbols	🚳	no bicycles
symbols	🚭	no smoking no smoking symbol
symbols	🚯	do not litter do not litter symbol
symbols	🚱	non-potable water non-potable water symbol
symbols	🚷	no pedestrians
symbols	📵	no mobile phones
symbols	🔞	no one under eighteen symbol underage
symbols	☢️	radioactive radioactive sign
symbols	☣️	biohazard biohazard sign
symbols	⬆️	arrow up upwards black arrow
symbols	↗️	arrow upper right north east arrow
symbols	➡️	arrow right black rightwards arrow
symbols	↘️	arrow lower right south east arrow
symbols	⬇️	arrow down downwards black arrow
symbols	↙️	arrow lower left south west arrow
symbols	⬅️	arrow left leftwards black arrow
symbols	↖️	arrow upper left north west arrow
symbols	↕️	arrow up down up down arrow
symbols	↔️	left right arrow
symbols	↩️	leftwards arrow with hook
symbols	↪️	arrow right hook rightwards arrow with hook
symbols	⤴️	arrow heading up arrow pointing rightwards then curving upwards
symbols	⤵️	arrow heading down arrow pointing rightwards then curving downwards
symbols	🔃	arrows clockwise clockwise downwards and upwards open circle arrows
symbols	🔄	anticlockwise downwards and upwards open circle arrows arrows counterclockwise
symbols	🔙	back back with leftwards arrow above
symbols	🔚	end end with leftwards arrow above
symbols	🔛	on on with exclamation mark with left right arrow above
symbols	🔜	soon soon with rightwards arrow above
symbols	🔝	top top with upwards arrow above
symbols	🛐	place of worship
symbols	⚛️	atom symbol
symbols	🕉️	om om symbol
symbols	✡️	star of david
symbols	☸️	wheel of dharma
symbols	☯️	yin yang
symbols	✝️	latin cross
symbols	☦️	orthodox cross
symbols	☪️	star and crescent
symbols	☮️	peace symbol
symbols	🕎	menorah with nine branches
symbols	🔯	six pointed star six pointed star with middle dot
symbols	🪯	khanda
symbols	♈	aries
symbols	♉	taurus
symbols	♊	gemini
symbols	♋	cancer
symbols	♌	leo
symbols	♍	virgo
symbols	♎	libra
symbols	♏	scorpius
symbols	♐	sagittarius
symbols	♑	capricorn
symbols	♒	aquarius
symbols	♓	pisces
symbols	⛎	ophiuchus
symbols	🔀	twisted rightwards arrows
symbols	🔁	clockwise rightwards and leftwards open circle arrows repeat
symbols	🔂	clockwise rightwards and leftwards open circle arrows with circled one overlay repeat one
symbols	▶️	arrow forward black right-pointing triangle
symbols	⏩	black right-pointing double triangle fast forward
symbols	⏭️	black right pointing double triangle with vertical bar next track button
symbols	⏯️	black right pointing triangle with double vertical bar play or pause button
symbols	◀️	arrow backward black left-pointing triangle
symbols	⏪	black left-pointing double triangle rewind
symbols	⏮️	black left pointing double triangle with vertical bar last track button
symbols	🔼	arrow up small up-pointing small red triangle
symbols	⏫	arrow double up black up-pointing double triangle
symbols	🔽	arrow down small down-pointing small red triangle
symbols	⏬	arrow double down black down-pointing double triangle
symbols	⏸️	double vertical bar pause button
symbols	⏹️	black square for stop stop button
symbols	⏺️	black circle for record record button
symbols	⏏️	eject eject button
symbols	🎦	cinema
symbols	🔅	low brightness low brightness symbol
symbols	🔆	high brightness high brightness symbol
symbols	📶	antenna with bars signal strength
symbols	🛜	wireless
symbols	📳	vibration mode
symbols	📴	mobile phone off
symbols	⚧️	transgender symbol
symbols	✖️	heavy multiplication x
symbols	➕	heavy plus sign
symbols	➖	heavy minus sign
symbols	➗	heavy division sign
symbols	🟰	heavy equals sign
symbols	♾️	infinity
symbols	‼️	bangbang double exclamation mark
symbols	⁉️	exclamation question mark interrobang
symbols	❓	black question mark ornament question
symbols	❔	grey question white question mark ornament
symbols	❕	grey exclamation white exclamation mark ornament
symbols	❗	exclamation heavy exclamation mark heavy exclamation mark symbol
symbols	〰️	wavy dash
symbols	💱	currency exchange
symbols	💲	heavy dollar sign
symbols	♻️	black universal recycling symbol recycle
symbols	⚜️	fleur de lis fleur-de-lis
symbols	🔱	trident trident emblem
symbols	📛	name badge
symbols	🔰	beginner japanese symbol for beginner
symbols	⭕	heavy large circle o
symbols	✅	white check mark white heavy check mark
symbols	☑️	ballot box with check
symbols	✔️	heavy check mark
symbols	❌	cross mark x
symbols	❎	negative squared cross mark
symbols	➰	curly loop
symbols	➿	double curly loop loop
symbols	〽️	part alternation mark
symbols	✳️	eight spoked asterisk
symbols	✴️	eight pointed black star
symbols	❇️	sparkle
symbols	©️	copyright copyright sign
symbols	®️	registered registered sign
symbols	™️	tm trade mark sign
symbols	#️⃣	hash hash key
symbols	*️⃣	keycap star keycap: *
symbols	0️⃣	keycap 0 zero
symbols	1️⃣	keycap 1 one
symbols	2️⃣	keycap 2 two
symbols	3️⃣	keycap 3 three
symbols	4️⃣	four keycap 4
symbols	5️⃣	five keycap 5
symbols	6️⃣	keycap 6 six
symbols	7️⃣	keycap 7 seven
symbols	8️⃣	eight keycap 8
symbols	9️⃣	keycap 9 nine
symbols	🔟	keycap ten
symbols	🔠	capital abcd input symbol for latin capital letters
symbols	🔡	abcd input symbol for latin small letters
symbols	🔢	1234 input symbol for numbers
symbols	🔣	input symbol for symbols symbols
symbols	🔤	abc input symbol for latin letters
symbols	🅰️	a negative squared latin capital letter a
symbols	🆎	ab negative squared ab
symbols	🅱️	b negative squared latin capital letter b
symbols	🆑	cl squared cl
symbols	🆒	cool squared cool
symbols	🆓	free squared free
symbols	ℹ️	information source
symbols	🆔	id squared id
symbols	Ⓜ️	circled latin capital letter m m
symbols	🆕	new squared new
symbols	🆖	ng squared ng
symbols	🅾️	negative squared latin capital letter o o2
symbols	🆗	ok squared ok
symbols	🅿️	negative squared latin capital letter p parking
symbols	🆘	sos squared sos
symbols	🆙	squared up with exclamation mark up
symbols	🆚	squared vs vs
symbols	🈁	koko squared katakana koko
symbols	🈂️	sa squared katakana sa
symbols	🈷️	squared cjk unified ideograph-6708 u6708
symbols	🈶	squared cjk unified ideograph-6709 u6709
symbols	🈯	squared cjk unified ideograph-6307 u6307
symbols	🉐	circled ideograph advantage ideograph advantage
symbols	🈹	squared cjk unified ideograph-5272 u5272
symbols	🈚	squared cjk unified ideograph-7121 u7121
symbols	🈲	squared cjk unified ideograph-7981 u7981
symbols	🉑	accept circled ideograph accept
symbols	🈸	squared cjk unified ideograph-7533 u7533
symbols	🈴	squared cjk unified ideograph-5408 u5408
symbols	🈳	squared cjk unified ideograph-7a7a u7a7a
symbols	㊗️	circled ideograph congratulation congratulations
symbols	㊙️	circled ideograph secret secret
symbols	🈺	squared cjk unified ideograph-55b6 u55b6
symbols	🈵	squared cjk unified ideograph-6e80 u6e80
symbols	🔴	large red circle red circle
symbols	🟠	large orange circle
symbols	🟡	large yellow circle
symbols	🟢	large green circle
symbols	🔵	large blue circle
symbols	🟣	large purple circle
symbols	🟤	large brown circle
symbols	⚫	black circle medium black circle
symbols	⚪	medium white circle white circle
symbols	🟥	large red square
symbols	🟧	large orange square
symbols	🟨	large yellow square
symbols	🟩	large green square
symbols	🟦	large blue square
symbols	🟪	large purple square
symbols	🟫	large brown square
symbols	⬛	black large square
symbols	⬜	white large square
symbols	◼️	black medium square
symbols	◻️	white medium square
symbols	◾	black medium small square
symbols	◽	white medium small square
symbols	▪️	black small square
symbols	▫️	white small square
symbols	🔶	large orange diamond
symbols	🔷	large blue diamond
symbols	🔸	small orange diamond
symbols	🔹	small blue diamond
symbols	🔺	small red triangle up-pointing red triangle
symbols	🔻	down-pointing red triangle small red triangle down
symbols	💠	diamond shape with a dot inside
symbols	🔘	radio button
symbols	🔳	white square button
symbols	🔲	black square button
flags	🏁	checkered flag chequered flag
flags	🚩	triangular flag on post
flags	🎌	crossed flags
flags	🏴	waving black flag
flags	🏳️	waving white flag white flag
flags	🏳️‍🌈	rainbow flag rainbow-flag
flags	🏳️‍⚧️	transgender flag
flags	🏴‍☠️	pirate flag
flags	🇦🇨	ascension island flag flag-ac
flags	🇦🇩	andorra flag flag-ad
flags	🇦🇪	flag-ae united arab emirates flag
flags	🇦🇫	afghanistan flag flag-af
flags	🇦🇬	antigua & barbuda flag flag-ag
flags	🇦🇮	anguilla flag flag-ai
flags	🇦🇱	albania flag flag-al
flags	🇦🇲	armenia flag flag-am
flags	🇦🇴	angola flag flag-ao
flags	🇦🇶	antarctica flag flag-aq
flags	🇦🇷	argentina flag flag-ar
flags	🇦🇸	american samoa flag flag-as
flags	🇦🇹	austria flag flag-at
flags	🇦🇺	australia flag flag-au
flags	🇦🇼	aruba flag flag-aw
flags	🇦🇽	flag-ax åland islands flag
flags	🇦🇿	azerbaijan flag flag-az
flags	🇧🇦	bosnia & herzegovina flag flag-ba
flags	🇧🇧	barbados flag flag-bb
flags	🇧🇩	bangladesh flag flag-bd
flags	🇧🇪	belgium flag flag-be
flags	🇧🇫	burkina faso flag flag-bf
flags	🇧🇬	bulgaria flag flag-bg
flags	🇧🇭	bahrain flag flag-bh
flags	🇧🇮	burundi flag flag-bi
flags	🇧🇯	benin flag flag-bj
flags	🇧🇱	flag-bl st. barthélemy flag
flags	🇧🇲	bermuda flag flag-bm
flags	🇧🇳	brunei flag flag-bn
flags	🇧🇴	bolivia flag flag-bo
flags	🇧🇶	caribbean netherlands flag flag-bq
flags	🇧🇷	brazil flag flag-br
flags	🇧🇸	bahamas flag flag-bs
flags	🇧🇹	bhutan flag flag-bt
flags	🇧🇻	bouvet island flag flag-bv
flags	🇧🇼	botswana flag flag-bw
flags	🇧🇾	belarus flag flag-by
flags	🇧🇿	belize flag flag-bz
flags	🇨🇦	canada flag flag-ca
flags	🇨🇨	cocos (keeling) islands flag flag-cc
flags	🇨🇩	congo - kinshasa flag flag-cd
flags	🇨🇫	central african republic flag flag-cf
flags	🇨🇬	congo - brazzaville flag flag-cg
flags	🇨🇭	flag-ch switzerland flag
flags	🇨🇮	côte d’ivoire flag flag-ci
flags	🇨🇰	cook islands flag flag-ck
flags	🇨🇱	chile flag flag-cl
flags	🇨🇲	cameroon flag flag-cm
flags	🇨🇳	china flag cn flag-cn
flags	🇨🇴	colombia flag flag-co
flags	🇨🇵	clipperton island flag flag-cp
flags	🇨🇷	costa rica flag flag-cr
flags	🇨🇺	cuba flag flag-cu
flags	🇨🇻	cape verde flag flag-cv
flags	🇨🇼	curaçao flag flag-cw
flags	🇨🇽	christmas island flag flag-cx
flags	🇨🇾	cyprus flag flag-cy
flags	🇨🇿	czechia flag flag-cz
flags	🇩🇪	de flag-de germany flag
flags	🇩🇬	diego garcia flag flag-dg
flags	🇩🇯	djibouti flag flag-dj
flags	🇩🇰	denmark flag flag-dk
flags	🇩🇲	dominica flag flag-dm
flags	🇩🇴	dominican republic flag flag-do
flags	🇩🇿	algeria flag flag-dz
flags	🇪🇦	ceuta & melilla flag flag-ea
flags	🇪🇨	ecuador flag flag-ec
flags	🇪🇪	estonia flag flag-ee
flags	🇪🇬	egypt flag flag-eg
flags	🇪🇭	flag-eh western sahara flag
flags	🇪🇷	eritrea flag flag-er
flags	🇪🇸	es flag-es spain flag
flags	🇪🇹	ethiopia flag flag-et
flags	🇪🇺	european union flag flag-eu
flags	🇫🇮	finland flag flag-fi
flags	🇫🇯	fiji flag flag-fj
flags	🇫🇰	falkland islands flag flag-fk
flags	🇫🇲	flag-fm micronesia flag
flags	🇫🇴	faroe islands flag flag-fo
flags	🇫🇷	flag-fr fr france flag
flags	🇬🇦	flag-ga gabon flag
flags	🇬🇧	flag-gb gb uk united kingdom flag
flags	🇬🇩	flag-gd grenada flag
flags	🇬🇪	flag-ge georgia flag
flags	🇬🇫	flag-gf french guiana flag
flags	🇬🇬	flag-gg guernsey flag
flags	🇬🇭	flag-gh ghana flag
flags	🇬🇮	flag-gi gibraltar flag
flags	🇬🇱	flag-gl greenland flag
flags	🇬🇲	flag-gm gambia flag
flags	🇬🇳	flag-gn guinea flag
flags	🇬🇵	flag-gp guadeloupe flag
flags	🇬🇶	equatorial guinea flag flag-gq
flags	🇬🇷	flag-gr greece flag
flags	🇬🇸	flag-gs south georgia & south sandwich islands flag
flags	🇬🇹	flag-gt guatemala flag
flags	🇬🇺	flag-gu guam flag
flags	🇬🇼	flag-gw guinea-bissau flag
flags	🇬🇾	flag-gy guyana flag
flags	🇭🇰	flag-hk hong kong sar china flag
flags	🇭🇲	flag-hm heard & mcdonald islands flag
flags	🇭🇳	flag-hn honduras flag
flags	🇭🇷	croatia flag flag-hr
flags	🇭🇹	flag-ht haiti flag
flags	🇭🇺	flag-hu hungary flag
flags	🇮🇨	canary islands flag flag-ic
flags	🇮🇩	flag-id indonesia flag
flags	🇮🇪	flag-ie ireland flag
flags	🇮🇱	flag-il israel flag
flags	🇮🇲	flag-im isle of man flag
flags	🇮🇳	flag-in india flag
flags	🇮🇴	british indian ocean territory flag flag-io
flags	🇮🇶	flag-iq iraq flag
flags	🇮🇷	flag-ir iran flag
flags	🇮🇸	flag-is iceland flag
flags	🇮🇹	flag-it it italy flag
flags	🇯🇪	flag-je jersey flag
flags	🇯🇲	flag-jm jamaica flag
flags	🇯🇴	flag-jo jordan flag
flags	🇯🇵	flag-jp japan flag jp
flags	🇰🇪	flag-ke kenya flag
flags	🇰🇬	flag-kg kyrgyzstan flag
flags	🇰🇭	cambodia flag flag-kh
flags	🇰🇮	flag-ki kiribati flag
flags	🇰🇲	comoros flag flag-km
flags	🇰🇳	flag-kn st. kitts & nevis flag
flags	🇰🇵	flag-kp north korea flag
flags	🇰🇷	flag-kr kr south korea flag
flags	🇰🇼	flag-kw kuwait flag
flags	🇰🇾	cayman islands flag flag-ky
flags	🇰🇿	flag-kz kazakhstan flag
flags	🇱🇦	flag-la laos flag
flags	🇱🇧	flag-lb lebanon flag
flags	🇱🇨	flag-lc st. lucia flag
flags	🇱🇮	flag-li liechtenstein flag
flags	🇱🇰	flag-lk sri lanka flag
flags	🇱🇷	flag-lr liberia flag
flags	🇱🇸	flag-ls lesotho flag
flags	🇱🇹	flag-lt lithuania flag
flags	🇱🇺	flag-lu luxembourg flag
flags	🇱🇻	flag-lv latvia flag
flags	🇱🇾	flag-ly libya flag
flags	🇲🇦	flag-ma morocco flag
flags	🇲🇨	flag-mc monaco flag
flags	🇲🇩	flag-md moldova flag
flags	🇲🇪	flag-me montenegro flag
flags	🇲🇫	flag-mf st. martin flag
flags	🇲🇬	flag-mg madagascar flag
flags	🇲🇭	flag-mh marshall islands flag
flags	🇲🇰	flag-mk north macedonia flag
flags	🇲🇱	flag-ml mali flag
flags	🇲🇲	flag-mm myanmar (burma) flag
flags	🇲🇳	flag-mn mongolia flag
flags	🇲🇴	flag-mo macao sar china flag
flags	🇲🇵	flag-mp northern mariana islands flag
flags	🇲🇶	flag-mq martinique flag
flags	🇲🇷	flag-mr mauritania flag
flags	🇲🇸	flag-ms montserrat flag
flags	🇲🇹	flag-mt malta flag
flags	🇲🇺	flag-mu mauritius flag
flags	🇲🇻	flag-mv maldives flag
flags	🇲🇼	flag-mw malawi flag
flags	🇲🇽	flag-mx mexico flag
flags	🇲🇾	flag-my malaysia flag
flags	🇲🇿	flag-mz mozambique flag
flags	🇳🇦	flag-na namibia flag
flags	🇳🇨	flag-nc new caledonia flag
flags	🇳🇪	flag-ne niger flag
flags	🇳🇫	flag-nf norfolk island flag
flags	🇳🇬	flag-ng nigeria flag
flags	🇳🇮	flag-ni nicaragua flag
flags	🇳🇱	flag-nl netherlands flag
flags	🇳🇴	flag-no norway flag
flags	🇳🇵	flag-np nepal flag
flags	🇳🇷	flag-nr nauru flag
flags	🇳🇺	flag-nu niue flag
flags	🇳🇿	flag-nz new zealand flag
flags	🇴🇲	flag-om oman flag
flags	🇵🇦	flag-pa panama flag
flags	🇵🇪	flag-pe peru flag
flags	🇵🇫	flag-pf french polynesia flag
flags	🇵🇬	flag-pg papua new guinea flag
flags	🇵🇭	flag-ph philippines flag
flags	🇵🇰	flag-pk pakistan flag
flags	🇵🇱	flag-pl poland flag
flags	🇵🇲	flag-pm st. pierre & miquelon flag
flags	🇵🇳	flag-pn pitcairn islands flag
flags	🇵🇷	flag-pr puerto rico flag
flags	🇵🇸	flag-ps palestinian territories flag
flags	🇵🇹	flag-pt portugal flag
flags	🇵🇼	flag-pw palau flag
flags	🇵🇾	flag-py paraguay flag
flags	🇶🇦	flag-qa qatar flag
flags	🇷🇪	flag-re réunion flag
flags	🇷🇴	flag-ro romania flag
flags	🇷🇸	flag-rs serbia flag
flags	🇷🇺	flag-ru ru russia flag
flags	🇷🇼	flag-rw rwanda flag
flags	🇸🇦	flag-sa saudi arabia flag
flags	🇸🇧	flag-sb solomon islands flag
flags	🇸🇨	flag-sc seychelles flag
flags	🇸🇩	flag-sd sudan flag
flags	🇸🇪	flag-se sweden flag
flags	🇸🇬	flag-sg singapore flag
flags	🇸🇭	flag-sh st. helena flag
flags	🇸🇮	flag-si slovenia flag
flags	🇸🇯	flag-sj svalbard & jan mayen flag
flags	🇸🇰	flag-sk slovakia flag
flags	🇸🇱	flag-sl sierra leone flag
flags	🇸🇲	flag-sm san marino flag
flags	🇸🇳	flag-sn senegal flag
flags	🇸🇴	flag-so somalia flag
flags	🇸🇷	flag-sr suriname flag
flags	🇸🇸	flag-ss south sudan flag
flags	🇸🇹	flag-st são tomé & príncipe flag
flags	🇸🇻	el salvador flag flag-sv
flags	🇸🇽	flag-sx sint maarten flag
flags	🇸🇾	flag-sy syria flag
flags	🇸🇿	eswatini flag flag-sz
flags	🇹🇦	flag-ta tristan da cunha flag
flags	🇹🇨	flag-tc turks & caicos islands flag
flags	🇹🇩	chad flag flag-td
flags	🇹🇫	flag-tf french southern territories flag
flags	🇹🇬	flag-tg togo flag
flags	🇹🇭	flag-th thailand flag
flags	🇹🇯	flag-tj tajikistan flag
flags	🇹🇰	flag-tk tokelau flag
flags	🇹🇱	flag-tl timor-leste flag
flags	🇹🇲	flag-tm turkmenistan flag
flags	🇹🇳	flag-tn tunisia flag
flags	🇹🇴	flag-to tonga flag
flags	🇹🇷	flag-tr türkiye flag
flags	🇹🇹	flag-tt trinidad & tobago flag
flags	🇹🇻	flag-tv tuvalu flag
flags	🇹🇼	flag-tw taiwan flag
flags	🇹🇿	flag-tz tanzania flag
flags	🇺🇦	flag-ua ukraine flag
flags	🇺🇬	flag-ug uganda flag
flags	🇺🇲	flag-um u.s. outlying islands flag
flags	🇺🇳	flag-un united nations flag
flags	🇺🇸	flag-us united states flag us
flags	🇺🇾	flag-uy uruguay flag
flags	🇺🇿	flag-uz uzbekistan flag
flags	🇻🇦	flag-va vatican city flag
flags	🇻🇨	flag-vc st. vincent & grenadines flag
flags	🇻🇪	flag-ve venezuela flag
flags	🇻🇬	british virgin islands flag flag-vg
flags	🇻🇮	flag-vi u.s. virgin islands flag
flags	🇻🇳	flag-vn vietnam flag
flags	🇻🇺	flag-vu vanuatu flag
flags	🇼🇫	flag-wf wallis & futuna flag
flags	🇼🇸	flag-ws samoa flag
flags	🇽🇰	flag-xk kosovo flag
flags	🇾🇪	flag-ye yemen flag
flags	🇾🇹	flag-yt mayotte flag
flags	🇿🇦	flag-za south africa flag
flags	🇿🇲	flag-zm zambia flag
flags	🇿🇼	flag-zw zimbabwe flag
flags	🏴󠁧󠁢󠁥󠁮󠁧󠁿	england flag flag-england
flags	🏴󠁧󠁢󠁳󠁣󠁴󠁿	flag-scotland scotland flag
flags	🏴󠁧󠁢󠁷󠁬󠁳󠁿	flag-wales wales flag
"""
}
