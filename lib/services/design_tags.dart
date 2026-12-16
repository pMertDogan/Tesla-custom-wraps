/// Tag taxonomy and auto-tagging for the gallery.
///
/// Tags are stored as lower-case ASCII slugs (`fenerbahce`, `istanbul`,
/// `camo`) so they filter cleanly across devices and URLs; display labels
/// carry the proper Turkish spelling.
class DesignTags {
  const DesignTags._();

  /// Slugs that select a whole collection rather than a single style.
  static const String football = 'football';
  static const String city = 'city';
  static const String custom = 'custom';
  static const String community = 'community';

  /// Theme filters shown on the first filter row: slug -> display label.
  static const Map<String, String> themes = {
    football: 'FOOTBALL',
    city: 'CITIES',
    custom: 'CUSTOM',
    community: 'COMMUNITY',
  };

  /// Human readable labels for curated tags. Anything missing falls back to
  /// a title-cased slug.
  static const Map<String, String> labels = {
    // Collections
    'football': 'Football',
    'city': 'Cities',
    'custom': 'Custom',
    'community': 'Community',
    // Clubs
    'galatasaray': 'Galatasaray',
    'fenerbahce': 'Fenerbahçe',
    'besiktas': 'Beşiktaş',
    'trabzonspor': 'Trabzonspor',
    'basaksehir': 'Başakşehir',
    'realmadrid': 'Real Madrid',
    'barcelona': 'Barcelona',
    'liverpool': 'Liverpool',
    'bayern': 'Bayern',
    'juventus': 'Juventus',
    // Cities
    'istanbul': 'İstanbul',
    'ankara': 'Ankara',
    'izmir': 'İzmir',
    'antalya': 'Antalya',
    'bursa': 'Bursa',
    'cappadocia': 'Cappadocia',
    'newyork': 'New York',
    'tokyo': 'Tokyo',
    // Colours
    'red': 'Red',
    'yellow': 'Yellow',
    'navy': 'Navy',
    'blue': 'Blue',
    'claret': 'Claret',
    'white': 'White',
    'gold': 'Gold',
    'orange': 'Orange',
    'black': 'Black',
    'green': 'Green',
    'pink': 'Pink',
    'sand': 'Sand',
    'brown': 'Brown',
    'snow': 'Snow',
    'stealth': 'Stealth',
    // Styles and motifs
    'camo': 'Camo',
    'digital': 'Digital',
    'meme': 'Meme',
    'holiday': 'Holiday',
    'gradient': 'Gradient',
    'space': 'Space',
    'grunge': 'Grunge',
    'dark': 'Dark',
    'geometric': 'Geometric',
    'pixel': 'Pixel',
    'retro': 'Retro',
    'vintage': 'Vintage',
    'minimal': 'Minimal',
    'sketch': 'Sketch',
    'graffiti': 'Graffiti',
    'neon': 'Neon',
    'cyber': 'Cyber',
    'racing': 'Racing',
    'clay': 'Clay',
    'matte': 'Matte',
    'rust': 'Rust',
    'wood': 'Wood',
    'nature': 'Nature',
    'funny': 'Funny',
    'pastel': 'Pastel',
    'animal': 'Animal',
    'pattern': 'Pattern',
    'cartoon': 'Cartoon',
    'floral': 'Floral',
    'lights': 'Lights',
    'skyline': 'Skyline',
    'sunset': 'Sunset',
    'dawn': 'Dawn',
    'night': 'Night',
    'waves': 'Waves',
    'mountains': 'Mountains',
    'balloons': 'Balloons',
    'monument': 'Monument',
    'coast': 'Coast',
    'clocktower': 'Clock Tower',
    'sun': 'Sun',
    'palms': 'Palms',
    'silk': 'Silk',
    'tulip': 'Tulip',
    'kilim': 'Kilim',
    'tiles': 'Tiles',
    'turkish': 'Turkish',
    'aurora': 'Aurora',
    'sakura': 'Sakura',
    'desert': 'Desert',
    'circuit': 'Circuit',
    'carbon': 'Carbon',
    'diamonds': 'Diamonds',
    'stripes': 'Stripes',
    'luxury': 'Luxury',
    'graphic': 'Graphic',
  };

  /// Display label of [slug].
  static String label(String slug) {
    final known = labels[slug];
    if (known != null) return known;
    return slug
        .split('-')
        .where((part) => part.isNotEmpty)
        .map((part) => part[0].toUpperCase() + part.substring(1))
        .join(' ');
  }

  /// Turns arbitrary user input into a tag slug (`Fenerbahçe` -> `fenerbahce`).
  static String slugify(String input) {
    const map = {
      'ç': 'c',
      'Ç': 'c',
      'ğ': 'g',
      'Ğ': 'g',
      'ı': 'i',
      'İ': 'i',
      'ö': 'o',
      'Ö': 'o',
      'ş': 's',
      'Ş': 's',
      'ü': 'u',
      'Ü': 'u',
      'â': 'a',
      'î': 'i',
      'û': 'u',
    };
    final buffer = StringBuffer();
    for (final rune in input.runes) {
      var ch = String.fromCharCode(rune);
      ch = map[ch] ?? ch;
      ch = ch.toLowerCase();
      if (RegExp(r'[a-z0-9]').hasMatch(ch)) {
        buffer.write(ch);
      } else if (buffer.isNotEmpty && !buffer.toString().endsWith('-')) {
        buffer.write('-');
      }
    }
    var slug = buffer.toString().replaceAll(RegExp('-+'), '-');
    if (slug.endsWith('-')) slug = slug.substring(0, slug.length - 1);
    if (slug.length > 24) slug = slug.substring(0, 24);
    if (slug.endsWith('-')) slug = slug.substring(0, slug.length - 1);
    return slug;
  }

  /// Tags for one of Tesla's built-in example wraps.
  static List<String> forPreset(String label) {
    final lower = label.toLowerCase();
    final tags = <String>[];
    void add(String tag) {
      if (tag.isNotEmpty && !tags.contains(tag)) tags.add(tag);
    }

    void addColours() {
      const colours = [
        'blue',
        'brown',
        'green',
        'pink',
        'sand',
        'snow',
        'stealth',
        'black',
        'purple',
        'red',
        'orange',
        'grey',
        'gray',
        'white',
      ];
      for (final colour in colours) {
        if (lower.contains(colour)) add(colour == 'gray' ? 'grey' : colour);
      }
    }

    if (lower.contains('camo')) {
      add('camo');
      if (lower.contains('digital')) add('digital');
      if (lower.contains('doge')) add('meme');
      if (lower.contains('xmas')) add('holiday');
      addColours();
    } else if (lower.startsWith('gradient')) {
      add('gradient');
      addColours();
    } else if (lower.contains('cosmic') ||
        lower.contains('space') ||
        lower.contains('galaxy')) {
      add('space');
      add('gradient');
    } else if (lower.contains('pixel')) {
      add('pixel');
      add('retro');
    } else if (lower.contains('vintage')) {
      add('retro');
      add('vintage');
      if (lower.contains('gradient')) add('gradient');
    } else if (lower == 'retro') {
      add('retro');
    } else if (lower.contains('graffiti')) {
      add('graffiti');
    } else if (lower.contains('acid')) {
      add('graffiti');
      add('neon');
    } else if (lower.contains('sakura')) {
      add('nature');
      add('floral');
      add('pink');
    } else if (lower.contains('leopard')) {
      add('animal');
      add('pattern');
    } else if (lower.contains('houndstooth')) {
      add('geometric');
      add('pattern');
    } else if (lower.contains('dot') || lower.contains('matrix')) {
      add('geometric');
      add('digital');
    } else if (lower.contains('divide')) {
      add('geometric');
    } else if (lower.contains('sketch')) {
      add('minimal');
      add('sketch');
    } else if (lower.contains('xray') || lower.contains('x-ray')) {
      add('cyber');
      add('dark');
    } else if (lower.contains('alpha')) {
      add('cyber');
      add('stealth');
    } else if (lower.contains('prototype')) {
      add('racing');
    } else if (lower.contains('clay')) {
      add('clay');
      add('matte');
    } else if (lower.contains('rust')) {
      add('rust');
      add('grunge');
    } else if (lower.contains('woody') || lower.contains('wood')) {
      add('wood');
      add('nature');
    } else if (lower.contains('sofa')) {
      add('funny');
      add('pattern');
    } else if (lower.contains('ice cream')) {
      add('funny');
      add('pastel');
    } else if (lower.contains('avocado')) {
      add('green');
      add('pattern');
    } else if (lower.contains('apocalypse')) {
      add('grunge');
      add('dark');
    } else if (lower.contains('valentine')) {
      add('holiday');
      add('pink');
    } else if (lower.contains('reindeer') || lower.contains('xmas')) {
      add('holiday');
    } else if (lower.contains('lights')) {
      add('holiday');
      add('lights');
    } else if (lower.contains('doge')) {
      add('meme');
    } else if (lower == 'ani' || lower == 'mika' || lower == 'rudi') {
      add('cartoon');
    } else if (lower.contains('string')) {
      add('holiday');
      add('lights');
    } else {
      add('graphic');
    }

    if (tags.isEmpty) add('graphic');
    return tags;
  }
}
