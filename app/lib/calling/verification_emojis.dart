/// Version 1 byte-to-emoji alphabet. Never reorder: both phones must use the
/// same mapping. Labels make comparison accessible and independent of glyph art.
final verificationAlphabet = List<(String, String)>.unmodifiable(
  _alphabet.split(',').map((entry) {
    final parts = entry.trim().split('=');
    return (parts[0], parts[1]);
  }),
);

/// Twelve bytes are 96 comparison bits. These are public comparison data, never
/// an encryption key. Call codes come exclusively from the native TLS exporter.
List<(String, String)> verificationEmojis(String code) {
  if (!RegExp(r'^[0-9a-f]{24}$').hasMatch(code)) {
    throw const FormatException('Invalid verification code');
  }
  return List.unmodifiable([
    for (var i = 0; i < code.length; i += 2)
      verificationAlphabet[int.parse(code.substring(i, i + 2), radix: 16)],
  ]);
}

/// A separate, stable device code is only for reviewing a blocked key change.
/// It must not be presented as the dynamic code for an encrypted call.
String deviceComparison(String fingerprint) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint)) {
    throw const FormatException('Invalid device identity');
  }
  return fingerprint.substring(0, 24);
}

const _alphabet = '''
🐶=Dog,🐱=Cat,🐭=Mouse,🐹=Hamster,🐰=Rabbit,🦊=Fox,🐻=Bear,🐼=Panda,🐨=Koala,🐯=Tiger,🦁=Lion,🐮=Cow,🐷=Pig,🐸=Frog,🐵=Monkey,🦍=Gorilla,
🐔=Chicken,🐧=Penguin,🐦=Bird,🦆=Duck,🦅=Eagle,🦉=Owl,🦇=Bat,🐺=Wolf,🐗=Boar,🐴=Horse,🦄=Unicorn,🐝=Bee,🦋=Butterfly,🐌=Snail,🐞=Ladybird,🐜=Ant,
🦗=Cricket,🕷️=Spider,🦂=Scorpion,🐢=Turtle,🐍=Snake,🦎=Lizard,🐙=Octopus,🦑=Squid,🦐=Shrimp,🦞=Lobster,🦀=Crab,🐟=Fish,🐬=Dolphin,🐳=Whale,🦈=Shark,🐊=Crocodile,
🌱=Seedling,🌵=Cactus,🌴=Palm,🌲=Pine,🌳=Tree,🍀=Clover,🍁=Maple,🍄=Mushroom,🌹=Rose,🌻=Sunflower,🌷=Tulip,🌸=Blossom,🌺=Hibiscus,💐=Bouquet,🍂=Leaves,🎋=Bamboo,
🍎=Apple,🍐=Pear,🍊=Orange,🍋=Lemon,🍌=Banana,🍉=Watermelon,🍇=Grapes,🍓=Strawberry,🍈=Melon,🍒=Cherries,🍑=Peach,🍍=Pineapple,🥥=Coconut,🥝=Kiwi,🥑=Avocado,🍆=Eggplant,
🥔=Potato,🥕=Carrot,🌽=Corn,🌶️=Chili,🥒=Cucumber,🥦=Broccoli,🧄=Garlic,🧅=Onion,🥜=Peanut,🌰=Chestnut,🍞=Bread,🥐=Croissant,🥖=Baguette,🥨=Pretzel,🧀=Cheese,🥚=Egg,
🥞=Pancakes,🧇=Waffle,🥓=Bacon,🍔=Burger,🍟=Fries,🍕=Pizza,🌭=Hotdog,🥪=Sandwich,🌮=Taco,🌯=Burrito,🥟=Dumpling,🍣=Sushi,🍝=Spaghetti,🍚=Rice,🍛=Curry,🍜=Noodles,
🍦=Ice cream,🍧=Shaved ice,🎂=Cake,🧁=Cupcake,🥧=Pie,🍫=Chocolate,🍬=Candy,🍭=Lollipop,🍮=Custard,🍯=Honey,🍪=Cookie,🍩=Doughnut,🍿=Popcorn,🥛=Milk,🫖=Teapot,☕=Coffee,
⚽=Football,🏀=Basketball,🏈=American football,⚾=Baseball,🎾=Tennis,🏐=Volleyball,🎱=Pool,🏓=Table tennis,🏸=Badminton,🥊=Boxing glove,🥋=Martial arts,🥅=Goal,⛳=Golf,🏹=Archery,🎣=Fishing,🤿=Diving,
🎿=Skis,🛷=Sled,⛸️=Ice skate,🛹=Skateboard,🛼=Roller skate,🏆=Trophy,🥇=Gold medal,🎖️=Military medal,🎯=Target,🎮=Controller,🕹️=Joystick,🎲=Dice,🧩=Puzzle,♟️=Chess,🎰=Slot machine,🎳=Bowling,
🚗=Car,🚕=Taxi,🚌=Bus,🚎=Trolleybus,🏎️=Race car,🚓=Police car,🚑=Ambulance,🚒=Fire engine,🚚=Truck,🚜=Tractor,🛵=Scooter,🏍️=Motorcycle,🚲=Bicycle,🚂=Train,✈️=Airplane,🚁=Helicopter,
🚀=Rocket,🛸=Flying saucer,⛵=Sailboat,🚤=Speedboat,🛳️=Cruise ship,⚓=Anchor,🚦=Traffic light,⛽=Fuel pump,🏠=House,🏰=Castle,⛺=Tent,🏥=Hospital,🏫=School,🏭=Factory,⛲=Fountain,🗼=Tower,
☀️=Sun,🌙=Moon,⭐=Star,🌈=Rainbow,☁️=Cloud,⚡=Lightning,🔥=Fire,💧=Droplet,❄️=Snowflake,☃️=Snowman,🌊=Wave,🌋=Volcano,🏔️=Mountain,🏝️=Island,🌍=Globe,🪐=Planet,
🎸=Guitar,🎹=Piano,🎺=Trumpet,🎻=Violin,🥁=Drum,🎷=Saxophone,🎤=Microphone,🎧=Headphones,🎬=Clapperboard,📷=Camera,📺=Television,📻=Radio,☎️=Telephone,💡=Light bulb,🔦=Flashlight,🕯️=Candle,
🔑=Key,🔒=Lock,🔔=Bell,⏰=Alarm clock,⌛=Hourglass,🧭=Compass,🔭=Telescope,🔬=Microscope,🧲=Magnet,🧪=Test tube,💎=Diamond,👑=Crown,🎩=Top hat,👓=Glasses,👟=Shoe,🎒=Backpack,
📚=Books,✏️=Pencil,✂️=Scissors,📌=Pin,📎=Paperclip,📏=Ruler,✉️=Envelope,📦=Parcel,🎁=Gift,🎈=Balloon,🧸=Teddy bear,🪁=Kite,🪀=Yo-yo,🧵=Thread,🧶=Yarn,🧹=Broom
''';
