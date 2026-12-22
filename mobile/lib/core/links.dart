/// Addresses the app points to. Links that come with the news are checked by
/// webUri() in data/models.dart; these are the app's own.
library;

/// The Telegram channel and bot that carry the same edition.
final channelUrl = Uri.parse('https://t.me/BCSDailyNews');
final botUrl = Uri.parse('https://t.me/BCSNWZ_bot');

/// The commission that holds the exam: notices, dates, syllabus, results.
final commissionUrl = Uri.parse('https://bpsc.gov.bd');

/// Whose reports the editions are made from, as on the contact page
/// (assets/legal.json).
final publishers = [
  ('প্রথম আলো', Uri.parse('https://www.prothomalo.com/')),
  ('The Daily Star', Uri.parse('https://www.thedailystar.net/')),
  ('BBC News বাংলা', Uri.parse('https://www.bbc.com/bengali')),
  ('BBC News', Uri.parse('https://www.bbc.com/news')),
  ('UN News', Uri.parse('https://news.un.org/en/')),
  ('ScienceDaily', Uri.parse('https://www.sciencedaily.com/')),
];

/// Whose page [link] is, in the publisher's own words. The feed calls some by
/// a part of the paper, as in 'UN News — All'.
String publisherOf(Uri link, String name) {
  for (final (known, home) in publishers) {
    if (link.host == home.host && link.path.startsWith(home.path)) return known;
  }
  return name.split(' — ').first;
}

const channelHandle = '@BCSDailyNews';
const botHandle = '@BCSNWZ_bot';

/// The app's id, on the phone and on Google Play.
const appId = 'net.shahriarahmed.bcsdailynews';

/// The owner's domain or one below it.
bool isOwnHost(String host) => host == 'shahriarahmed.net' || host.endsWith('.shahriarahmed.net');

/// The app's page on Google Play.
final playPage = Uri.parse('https://play.google.com/store/apps/details?id=$appId');

/// A page that a newer version of the app may be offered on. The feed's
/// settings are not signed, so whoever could change them must not be able to
/// send readers to an app of their own. Nothing may follow the address: of two
/// ids Google Play takes the first, and `?comment=` opens a stranger's words
/// under a post.
bool isUpdatePage(Uri u) => u == playPage || (_isBare(u) && ((u.host == 't.me' && _post.hasMatch(u.path)) || (u.host == 'github.com' && _releases.hasMatch(u.path))));

/// A page of the owner's, which the feed's settings may name.
bool isOwnPage(Uri u) => isUpdatePage(u) || (_isPlain(u) && isOwnHost(u.host)) || (_isBare(u) && u.host == 't.me' && _ownTelegram.contains(u.pathSegments.firstOrNull));

bool _isPlain(Uri u) => u.isScheme('https') && !u.hasPort && u.userInfo.isEmpty;
bool _isBare(Uri u) => _isPlain(u) && !u.hasQuery && !u.hasFragment;
final _post = RegExp(r'^/BCSDailyNews/\d{1,9}$');
final _releases = RegExp(r'^/fr-ost/[A-Za-z0-9._-]+/releases(/|$)');
const _ownTelegram = {'BCSDailyNews', 'BCSNWZ_bot', 'igfrostt'};

/// The developer, as on shahriarahmed.net.
abstract final class Developer {
  static const name = 'Shahriar Ahmed';
  static const fullName = 'Shahriar Ahmed Tushar';
  static const email = 'shahriar.bmb@gmail.com';

  /// A user name to look up in WhatsApp; it has no link of its own.
  static const whatsApp = 'ig.frostt';
  static final site = Uri.parse('https://shahriarahmed.net');
  static final telegram = Uri.parse('https://t.me/igfrostt');
  static final facebook = Uri.parse('https://www.facebook.com/ig.frostt');
  static final instagram = Uri.parse('https://www.instagram.com/ig.frostt');
  static final x = Uri.parse('https://x.com/0x_nation');
  static final linkedIn = Uri.parse('https://www.linkedin.com/in/shahriar-bmb/');
  static final gitHub = Uri.parse('https://github.com/fr-ost');
  static final orcid = Uri.parse('https://orcid.org/0009-0005-3432-7559');
  static final scholar = Uri.parse('https://scholar.google.com/citations?user=Z7z7L_kAAAAJ');
  static final uniqueLabs = Uri.parse('https://www.uniquelabs.org');

  /// All of Unique Labs' Chrome extensions.
  static const extensions = ['UnfollowX Pro', 'GrowX', 'Unique PDF', 'FrameShot', 'Twofold', 'Rowlio', 'ScoreX', 'XAICG', 'UniqueFarm'];

  /// The research paper, written with others.
  static const paper = 'Solvent-dependent nonlinear optical response and potential Mcl-1 antagonist activity of an azo–hydrazone derivative: Experimental and theoretical studies';
  static const journal = 'Journal of Molecular Structure';
  static final paperDate = DateTime.utc(2026, 4, 17);
}
