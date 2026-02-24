// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Livefy';

  @override
  String get invalidCred => 'Invalid username or password';

  @override
  String get login => 'Login';

  @override
  String get loginTitleMsg => 'Enter your details to login';

  @override
  String get userNameTitle => 'User Name*';

  @override
  String get userNameHint => 'Enter your username';

  @override
  String get userNameErr => 'Please enter your username';

  @override
  String get passwordTitle => 'Password*';

  @override
  String get passwordHint => 'Enter your password';

  @override
  String get passwordErr => 'Please enter your password';

  @override
  String get recentEvents => 'Recent Events';

  @override
  String get errInLoadingEvents => 'Error loading events';

  @override
  String get retry => 'Retry';

  @override
  String get startLiveMonitoring => 'Tap to start live monitoring';

  @override
  String get errorInFullScreen => 'Error opening fullscreen:';
}
