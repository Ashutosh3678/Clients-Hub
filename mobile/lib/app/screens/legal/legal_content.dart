enum LegalDocument { privacy, terms }

class LegalSection {
  const LegalSection(this.title, {this.body, this.points = const []});

  final String title;
  final String? body;
  final List<String> points;
}

class LegalContent {
  const LegalContent._();

  static const appName = 'Clients Hub';
  static const contactEmail = 'istudio2512@gmail.com';
  static const lastUpdated = '7 December 2026';

  static String title(LegalDocument doc) => switch (doc) {
    LegalDocument.privacy => 'Privacy Policy',
    LegalDocument.terms => 'Terms & Conditions',
  };

  static String intro(LegalDocument doc) => switch (doc) {
    LegalDocument.privacy =>
      '$appName helps photographers and studios manage clients, shoots, '
          'payments, invoices, and collaborate securely with other '
          'photographers. This policy explains what information we collect, '
          'why we collect it and the choices you have.',
    LegalDocument.terms =>
      'These terms govern your use of $appName. By creating an account or '
          'using the app, you agree to them. If you do not agree, please do '
          'not use the app.',
  };

  static List<LegalSection> sections(LegalDocument doc) => switch (doc) {
    LegalDocument.privacy => _privacy,
    LegalDocument.terms => _terms,
  };

  static const _privacy = [
    LegalSection(
      'Information you give us',
      points: [
        'Account details: username, email address, phone number and password '
            '(stored only in encrypted, hashed form).',
        'Google and Apple sign-in: your name, email and profile picture, if '
            'you choose to sign in with Google or Apple.',
        'Studio profile: studio and owner name, address, city, specialties, '
            'logo, social links, UPI ID and payment QR code.',
        'Business records you add: clients, shoots and multi-session events, '
            'deliverables, payments, payment proofs, expenses, estimates and '
            'invoices.',
        'Collaboration requests: shoot requirements, dates, budgets, gear '
            'needs and locations you post to nearby photographers.',
      ],
    ),
    LegalSection(
      'Messages and end-to-end encryption',
      body:
          '$appName provides direct 1-to-1 and group messaging between studios '
          'and photographers. Messages, attachments and shared locations in '
          'chat are end-to-end encrypted on your device before leaving your '
          'phone. Our servers only store your device identifiers, public key '
          'bundles and encrypted message envelopes to deliver messages when '
          'you are online or offline — we cannot read your chat messages. Your '
          'decrypted chat history is stored locally on your device, and you '
          'can clear or delete any chat at any time. Message notifications '
          'show only the sender or group name without exposing message text.',
    ),
    LegalSection(
      'Location information',
      body:
          '$appName uses location information only when you choose to set a '
          'studio or event venue (via address search, pasted map links or GPS) '
          'or share your current location in chat, and to help match nearby '
          'photographers in Discover. We never track your location in the '
          'background. Address searches and map coordinate lookups are '
          'processed through OpenStreetMap-based geocoding services.',
    ),
    LegalSection(
      'Information about your clients',
      body:
          'When you add a client, you store their name, phone number, address '
          'and shoot details in $appName. You are responsible for having your '
          'clients\' permission to store and use this information. We process '
          'it only to provide the app to you and never contact your clients '
          'for our own purposes.',
    ),
    LegalSection(
      'Photos and files',
      body:
          'Images and files you upload, such as your studio logo, payment QR '
          'code, payment proof screenshots and encrypted chat attachments, are '
          'stored securely with our cloud storage provider. $appName does not '
          'access your phone\'s gallery or camera unless you choose a photo to '
          'upload or capture, and we never scan, sell or use your images for '
          'advertising or AI training.',
    ),
    LegalSection(
      'How we use information',
      points: [
        'To create and secure your account, including email verification '
            'codes and password resets.',
        'To show your schedule, calendar sessions, clients, payments and '
            'reports in the app.',
        'To generate invoices and receipts with your studio branding.',
        'To power Photographer Discover, collaboration requests and '
            'real-time encrypted messaging.',
        'To send reminders and notifications related to your shoots and '
            'incoming messages.',
        'To fix problems, prevent misuse and improve the app.',
      ],
    ),
    LegalSection(
      'Sharing',
      body:
          'We do not sell your personal information or your clients\' '
          'information. Your public studio profile (studio name, city, '
          'specialties and logo) is visible to other signed-in users in '
          'Discover so you can connect and collaborate. Otherwise, we share '
          'data only with service providers that help run the app (cloud '
          'hosting, database, image storage, email delivery, geocoding, Google '
          'sign-in and Apple sign-in), only as needed to provide those '
          'services, or when required by law. Invoices and receipts are shared '
          'only when you choose to share them.',
    ),
    LegalSection(
      'Storage and security',
      body:
          'Your data is stored on secure servers and sent over encrypted '
          '(HTTPS / WSS) connections. Your sign-in session, cryptographic keys '
          'and local chat history are kept in secure storage on your device. '
          'No system is completely secure, so please keep your password '
          'private and sign out on shared devices.',
    ),
    LegalSection(
      'Retention and deletion',
      body:
          'We keep your data while your account is active. You can edit or '
          'delete clients, events, payments and invoices, and clear or delete '
          'local chats at any time. You can permanently delete your account '
          'from Profile > Account Settings > Delete Account or submit a '
          'request via our web deletion page (/delete-data), which removes '
          'your account and studio data from our active systems. Backups are '
          'cleared within a reasonable period.',
    ),
    LegalSection(
      'Your rights',
      body:
          'You can access, correct or delete your information from within the '
          'app, or contact us for help. Where applicable law, including '
          'India\'s Digital Personal Data Protection Act, 2023, gives you '
          'additional rights, we will honour them.',
    ),
    LegalSection(
      'Children',
      body:
          '$appName is a business tool meant for people aged 18 and over. We '
          'do not knowingly collect information from children.',
    ),
    LegalSection(
      'Changes to this policy',
      body:
          'We may update this policy from time to time. When we make important '
          'changes, we will let you know in the app. The date at the top shows '
          'when it was last updated.',
    ),
    LegalSection(
      'Contact us',
      body: 'For privacy questions or requests, email us at $contactEmail.',
    ),
  ];

  static const _terms = [
    LegalSection(
      'Using $appName',
      body:
          '$appName is a studio management and collaboration tool for '
          'photographers and videographers to manage clients, multi-session '
          'shoots, calendar schedules, deliverables, payments, expenses and '
          'invoices, discover nearby studios, post shoot or gear requirements, '
          'and communicate via encrypted messaging. You must be at least 18 '
          'years old and able to enter into a binding agreement to use it.',
    ),
    LegalSection(
      'Your account',
      points: [
        'Provide accurate studio and contact information and keep it up to '
            'date.',
        'Keep your password and device secure. You are responsible for all '
            'activity on your account.',
        'Tell us right away if you suspect unauthorised access.',
      ],
    ),
    LegalSection(
      'Your content and data',
      body:
          'You own everything you add to $appName, including client details, '
          'event records, logos, payment proofs, chat attachments and posted '
          'requests. You give us permission to store and process this content '
          'only to run the app for you. You confirm that you have the right to '
          'upload it and that you have your clients\' consent to store their '
          'details.',
    ),
    LegalSection(
      'Messaging, Discover and collaborations',
      body:
          '$appName offers end-to-end encrypted 1-to-1 and group chats, a '
          'Photographer Discover directory, and broadcast collaboration '
          'requests. Because chat contents are encrypted on your device, you '
          'are solely responsible for the messages, files and locations you '
          'send, as well as backing up or clearing your local chat history. '
          'Any bookings, gear rentals, rates or collaborations agreed with '
          'other photographers or studios are strictly between you and those '
          'users; $appName is not a party to and does not guarantee '
          'third-party studio engagements.',
    ),
    LegalSection(
      'Acceptable use',
      body: 'You agree not to:',
      points: [
        'Use the app for anything illegal, fraudulent or misleading.',
        'Upload content you do not have rights to, or that is offensive or '
            'harmful.',
        'Send spam, harassment, scams or unwanted messages to clients or '
            'other photographers through the app.',
        'Impersonate another photographer, studio or business in Discover or '
            'chat.',
        'Try to break, overload, reverse engineer or gain unauthorised access '
            'to the app or its servers.',
      ],
    ),
    LegalSection(
      'Invoices, payments and records',
      body:
          '$appName helps you prepare invoices, receipts and payment records, '
          'but it does not process payments or hold money. Payments happen '
          'directly between you and your clients through UPI, cash, bank '
          'transfer or other methods. You are responsible for the accuracy of '
          'your invoices, pricing and records, and for meeting your own tax '
          'and GST obligations.',
    ),
    LegalSection(
      'Your client relationships',
      body:
          'Bookings, contracts, deliverables, refunds and disputes are between '
          'you and your clients. $appName is not a party to these agreements '
          'and is not responsible for them.',
    ),
    LegalSection(
      'Availability',
      body:
          'We work to keep $appName running smoothly, but we cannot promise it '
          'will always be available or error free. We may update, change or '
          'discontinue features. Please keep your own copies of important '
          'invoices and records.',
    ),
    LegalSection(
      'Our app',
      body:
          'The $appName name, design and software belong to us. These terms do '
          'not give you any rights to them other than to use the app as '
          'intended.',
    ),
    LegalSection(
      'Ending your account',
      body:
          'You can stop using $appName and delete your account at any time '
          'from Profile > Account Settings > Delete Account or via our web '
          'deletion page (/delete-data). We may suspend or close accounts '
          'that break these terms or put other users or the service at risk.',
    ),
    LegalSection(
      'Disclaimer and liability',
      body:
          '$appName is provided "as is". To the fullest extent allowed by law, '
          'we are not liable for indirect or consequential losses, such as '
          'lost bookings, income or data, arising from your use of the app.',
    ),
    LegalSection(
      'Governing law',
      body:
          'These terms are governed by the laws of India. Any disputes will be '
          'handled by the courts of India.',
    ),
    LegalSection(
      'Changes to these terms',
      body:
          'We may update these terms from time to time. Continuing to use the '
          'app after an update means you accept the new terms.',
    ),
    LegalSection(
      'Contact us',
      body: 'Questions about these terms? Email us at $contactEmail.',
    ),
  ];
}
