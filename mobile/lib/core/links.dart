/// Addresses the app points to. Links that come with the news are checked by
/// webUri() in data/models.dart; these are the app's own.
library;

/// The Telegram channel and bot that carry the same edition.
final channelUrl = Uri.parse('https://t.me/BCSDailyNews');
final botUrl = Uri.parse('https://t.me/BCSNWZ_bot');

const channelHandle = '@BCSDailyNews';
const botHandle = '@BCSNWZ_bot';

/// The app's id, on the phone and on Google Play.
const appId = 'net.shahriarahmed.bcsdailynews';

/// The owner's domain or one below it.
bool isOwnHost(String host) => host == 'shahriarahmed.net' || host.endsWith('.shahriarahmed.net');

/// A page that a newer version of the app may be offered on. The feed's
/// settings are not signed, so whoever could change them must not be able to
/// send readers to an app of their own.
bool isUpdatePage(Uri u) =>
    _isPlain(u) &&
    switch (u.host) {
      'play.google.com' => u.path == '/store/apps/details' && u.queryParameters['id'] == appId,
      'github.com' => _releases.hasMatch(u.path),
      _ => false,
    };

/// A page of the owner's, which the feed's settings may name.
bool isOwnPage(Uri u) => isUpdatePage(u) || (_isPlain(u) && (isOwnHost(u.host) || (u.host == 't.me' && _ownTelegram.contains(u.pathSegments.firstOrNull))));

bool _isPlain(Uri u) => u.isScheme('https') && !u.hasPort && u.userInfo.isEmpty;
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
}
