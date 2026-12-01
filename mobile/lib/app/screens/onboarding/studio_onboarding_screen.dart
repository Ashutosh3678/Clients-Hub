import '../../providers/language_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../utils/app_image_picker.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/photographer_categories.dart';
import '../../utils/validators.dart';
import '../../widgets/avatar_crop_screen.dart';
import '../../widgets/category_selector_sheet.dart';
import '../../widgets/location_dropdowns.dart';
import '../../widgets/location_search_field.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/studio_button.dart';
import '../../widgets/studio_card.dart';
import '../../widgets/studio_text_field.dart';
import '../shell/app_shell.dart';

/// Shown after sign-in until the studio profile has every required field.
class StudioOnboardingScreen extends StatefulWidget {
  const StudioOnboardingScreen({super.key});

  @override
  State<StudioOnboardingScreen> createState() => _StudioOnboardingScreenState();
}

class _StudioOnboardingScreenState extends State<StudioOnboardingScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _studioName;
  late final TextEditingController _ownerName;
  late final TextEditingController _username;
  late final TextEditingController _phone;
  late final TextEditingController _email;
  late final TextEditingController _city;
  late final TextEditingController _state;
  late final TextEditingController _district;
  late final TextEditingController _country;
  late final TextEditingController _address;
  late final TextEditingController _specialties;
  late final TextEditingController _about;
  late final TextEditingController _instagram;
  late final TextEditingController _youtube;
  late final TextEditingController _website;
  late final TextEditingController _locationSearch;
  double? _studioLatitude;
  double? _studioLongitude;
  String? _studioPlaceId;
  bool _uploadingLogo = false;
  List<String> _selectedCategories = [];

  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthProvider>();
    final user = auth.user;
    final hasVerifiedMaps = auth.isLocationVerified;
    _studioName = TextEditingController(text: user?.studioName ?? '');
    _ownerName = TextEditingController(text: user?.ownerName ?? '');
    _username = TextEditingController(text: user?.username ?? '');
    _phone = TextEditingController(text: Validators.normalizePhone(user?.phone ?? ''));
    _email = TextEditingController(text: user?.email ?? '');
    _city = TextEditingController(text: user?.city ?? '');
    _state = TextEditingController(text: user?.state ?? '');
    _district = TextEditingController(text: user?.district ?? '');
    _country = TextEditingController(text: 'India');
    _specialties = TextEditingController(text: user?.specialties ?? '');
    _about = TextEditingController(text: user?.about ?? '');
    _instagram = TextEditingController(text: user?.instagram ?? '');
    _youtube = TextEditingController(text: user?.youtube ?? '');
    _website = TextEditingController(text: user?.website ?? '');
    _selectedCategories = List<String>.from(user?.categories ?? []);

    if (hasVerifiedMaps && user?.hasVerifiedLocation == true) {
      _address = TextEditingController(text: user?.address ?? '');
      _locationSearch = TextEditingController(text: user?.address ?? '');
      _studioLatitude = user?.latitude;
      _studioLongitude = user?.longitude;
    } else {
      _address = TextEditingController(text: '');
      _locationSearch = TextEditingController(text: '');
      _studioLatitude = null;
      _studioLongitude = null;
    }
  }

  @override
  void dispose() {
    for (final c in [
      _studioName,
      _ownerName,
      _username,
      _phone,
      _email,
      _city,
      _state,
      _district,
      _country,
      _address,
      _specialties,
      _about,
      _instagram,
      _youtube,
      _website,
      _locationSearch,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _required(String? value, String message) =>
      (value == null || value.trim().isEmpty) ? message : null;

  Future<void> _pickLogo(ImageSource source) async {
    try {
      final picked = await AppImagePicker.pickImage(
        context,
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
      );
      if (picked == null || !mounted) return;
      final original = await picked.readAsBytes();
      if (!mounted) return;
      final cropped = await AvatarCropScreen.open(
        context,
        bytes: original,
        filename: picked.name,
      );
      if (cropped == null || !mounted) return;
      setState(() => _uploadingLogo = true);
      final auth = context.read<AuthProvider>();
      final ok = await auth.uploadLogo(cropped.bytes, cropped.filename);
      if (!mounted) return;
      setState(() => _uploadingLogo = false);
      if (ok) {
        AppSnackBar.success(context, 'Studio photo uploaded.');
      } else {
        AppSnackBar.error(
            context, auth.errorMessage ?? 'Could not upload photo.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploadingLogo = false);
        AppSnackBar.error(context, 'Failed to pick or upload photo: $e');
      }
    }
  }

  void _showLogoSourcePicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.cardBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.photo_library_outlined,
                    color: sheetContext.accentColor),
                title: Text('Choose from Gallery',
                    style: TextStyle(color: sheetContext.textMain)),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _pickLogo(ImageSource.gallery);
                },
              ),
              ListTile(
                leading: Icon(Icons.camera_alt_outlined,
                    color: sheetContext.accentColor),
                title: Text('Take a Photo',
                    style: TextStyle(color: sheetContext.textMain)),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _pickLogo(ImageSource.camera);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      HapticFeedback.heavyImpact();
      AppSnackBar.error(context, 'Please fix the highlighted fields.');
      return;
    }
    if (_studioLatitude == null ||
        _studioLongitude == null ||
        _studioLatitude == 0.0 ||
        _studioLongitude == 0.0 ||
        _address.text.trim().isEmpty) {
      HapticFeedback.heavyImpact();
      AppSnackBar.error(
        context,
        'Studio location via Google Maps is mandatory. Please link your studio location to proceed.',
      );
      return;
    }
    final auth = context.read<AuthProvider>();
    final payload = <String, dynamic>{
      'studioName': _studioName.text.trim(),
      'ownerName': _ownerName.text.trim(),
      'phone': _phone.text.trim(),
      if (_email.text.trim().isNotEmpty) 'email': _email.text.trim(),
      'city': _city.text.trim().isNotEmpty
          ? _city.text.trim()
          : (_district.text.trim().isNotEmpty
              ? _district.text.trim()
              : (_state.text.trim().isNotEmpty ? _state.text.trim() : 'Studio City')),
      'state': _state.text.trim(),
      'district': _district.text.trim(),
      'country': _country.text.trim(),
      'address': _address.text.trim(),
      'specialties': _specialties.text.trim().isNotEmpty
          ? _specialties.text.trim()
          : (_selectedCategories.isNotEmpty ? _selectedCategories.join(', ') : 'Photography'),
      'about': _about.text.trim().isNotEmpty ? _about.text.trim() : 'Photography Studio',
      'instagram': _instagram.text.trim(),
      'youtube': _youtube.text.trim(),
      'website': _website.text.trim(),
      'categories': _selectedCategories,
    };
    if (_studioLatitude != null) payload['latitude'] = _studioLatitude;
    if (_studioLongitude != null) payload['longitude'] = _studioLongitude;
    if (_studioLatitude != null && _studioLongitude != null) {
      // Locations can only be picked through Google Maps search or a
      // Google Maps link, so the server marks the studio as verified.
      payload['locationVerified'] = true;
      if (_studioPlaceId != null) payload['locationPlaceId'] = _studioPlaceId;
    }
    final ok = await auth.updateProfile(payload);
    if (!mounted) return;
    if (ok) {
      await auth.completeOnboarding();
      if (!mounted) return;
      AppSnackBar.success(context, 'Welcome aboard! Your studio is ready.');
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AppShell(key: ValueKey('home'))),
        (route) => false,
      );
    } else {
      AppSnackBar.error(
        context,
        auth.errorMessage ?? 'Could not save your profile. Please try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    final busy = auth.isLoading || _uploadingLogo;
    final accent = context.accentColor;

    return Scaffold(
      backgroundColor: AppColors.scaffoldBackground(context),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Form(
              key: _formKey,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  16,
                  20,
                  32 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: busy ? null : auth.logout,
                      icon: const Icon(Icons.logout_rounded, size: 16),
                      label: Text(context.tr('Sign out')),
                    ),
                  ),
                  Text(
                    context.tr('Set up your studio'),
                    style: GoogleFonts.playfairDisplay(
                      color: context.textMain,
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.tr('Tell us about your photography studio. These details appear on your receipts and profile.'),
                    style: GoogleFonts.plusJakartaSans(
                      color: context.textMuted,
                      fontSize: 13.5,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: accent.withValues(alpha: 0.35),
                              width: 2.5,
                            ),
                          ),
                          child: ProfileAvatar(logoUrl: user?.logoUrl, size: 96),
                        ),
                        if (_uploadingLogo)
                          const SizedBox(
                            width: 32,
                            height: 32,
                            child: CircularProgressIndicator(strokeWidth: 3),
                          ),
                        Positioned(
                          right: 2,
                          bottom: 2,
                          child: Material(
                            color: accent,
                            shape: const CircleBorder(),
                            elevation: 4,
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: busy ? null : _showLogoSourcePicker,
                              child: const Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.camera_alt_rounded,
                                    size: 16, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      context.tr('Studio logo (optional)'),
                      style: TextStyle(color: context.textMuted, fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 24),
                  _section('Studio Details'),
                  StudioCard(
                    child: Column(
                      children: [
                        StudioTextField(
                          label: 'Studio name *',
                          hint: 'e.g. Royal Lens Studios',
                          controller: _studioName,
                          prefixIcon: Icons.apartment_outlined,
                          validator: (v) =>
                              _required(v, 'Enter your studio name'),
                        ),
                        const SizedBox(height: 14),
                        StudioTextField(
                          label: 'Owner name *',
                          hint: 'Enter your full personal name (e.g. Rahul Sharma)',
                          controller: _ownerName,
                          prefixIcon: Icons.person_outline_rounded,
                          helperText: 'Required: Your real personal name as the studio owner',
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) {
                              return 'Owner name is required';
                            }
                            if (v.trim().length < 2) {
                              return 'Enter at least 2 characters';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 14),
                        StudioTextField(
                          label: 'Username (Locked)',
                          hint: 'username',
                          controller: _username,
                          readOnly: true,
                          enabled: false,
                          prefixIcon: Icons.alternate_email_rounded,
                          suffixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
                          helperText: 'Your unique handle set during sign up',
                        ),
                        const SizedBox(height: 14),
                        StudioTextField(
                          label: 'Specialties *',
                          hint: 'Weddings, portraits, commercial...',
                          controller: _specialties,
                          prefixIcon: Icons.auto_awesome_outlined,
                          validator: (v) =>
                              _required(v, 'Enter what you specialise in'),
                        ),
                        const SizedBox(height: 14),
                        _buildCategorySelector(context),
                        const SizedBox(height: 14),
                        StudioTextField(
                          label: 'About your studio *',
                          hint: 'Tell clients what makes your studio special',
                          controller: _about,
                          maxLines: 3,
                          validator: (v) =>
                              _required(v, 'Write a short description'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  _section('Contact & Location'),
                  StudioCard(
                    child: Column(
                      children: [
                        StudioTextField(
                          label: 'Mobile number *',
                          hint: '9876543210',
                          controller: _phone,
                          keyboardType: TextInputType.phone,
                          prefixIcon: Icons.phone_outlined,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(10),
                          ],
                          validator: Validators.phone,
                        ),
                        const SizedBox(height: 14),
                        StudioTextField(
                          label: 'Email (Locked)',
                          hint: 'studio@email.com',
                          controller: _email,
                          readOnly: true,
                          enabled: false,
                          prefixIcon: Icons.mail_outline_rounded,
                          suffixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
                          helperText: 'Registered account email (cannot be edited here)',
                        ),
                        const SizedBox(height: 14),
                        // Studio Location — geocodes venue to lat/lng automatically
                        LocationSearchField(
                          label: 'Studio Location *',
                          hint: 'Search studio address or venue…',
                          controller: _locationSearch,
                          initialLatitude: _studioLatitude,
                          initialLongitude: _studioLongitude,
                          onLocationSelected: (result) {
                            setState(() {
                              _studioLatitude = result.latitude;
                              _studioLongitude = result.longitude;
                              _studioPlaceId = result.placeId;
                              if (result.country != null && result.country!.trim().isNotEmpty) {
                                _country.text = result.country!.trim();
                              }
                              if (result.city != null && result.city!.isNotEmpty) {
                                _city.text = result.city!;
                              }
                              if (result.state != null && result.state!.isNotEmpty) {
                                _state.text = result.state!;
                              }
                              if (result.district != null && result.district!.isNotEmpty) {
                                _district.text = result.district!;
                              }
                              if (result.displayName.isNotEmpty) {
                                _address.text = result.displayName;
                                final lower = result.displayName.toLowerCase();
                                if (_city.text.trim().isEmpty) {
                                  if (lower.contains('hyderabad')) _city.text = 'Hyderabad';
                                  if (lower.contains('secunderabad')) _city.text = 'Secunderabad';
                                  if (lower.contains('warangal')) _city.text = 'Warangal';
                                }
                                if (_state.text.trim().isEmpty) {
                                  if (lower.contains('telangana')) _state.text = 'Telangana';
                                  if (lower.contains('andhra pradesh')) _state.text = 'Andhra Pradesh';
                                }
                                if (_district.text.trim().isEmpty) {
                                  if (lower.contains('hyderabad')) _district.text = 'Hyderabad';
                                }
                              }
                            });
                          },
                        ),
                        const SizedBox(height: 14),
                        LocationDropdowns(
                          countryController: _country,
                          stateController: _state,
                          districtController: _district,
                          cityController: _city,
                          stateValidator: (v) => _required(v, 'Enter or select your state / region'),
                          districtValidator: (v) => _required(v, 'Enter or select your district / city'),
                        ),
                        const SizedBox(height: 14),
                        StudioTextField(
                          label: 'Studio address *',
                          hint: 'Link your studio location above to fill address',
                          controller: _address,
                          readOnly: true,
                          prefixIcon: Icons.place_outlined,
                          suffixIcon: const Icon(Icons.lock_outline_rounded, size: 16),
                          helperText: 'Auto-filled from Google Maps location link',
                          maxLines: 2,
                          validator: (v) => _required(
                            v,
                            'Studio address is required. Please link your Google Maps location above',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  _section('Socials (optional)'),
                  StudioCard(
                    child: Column(
                      children: [
                        StudioTextField(
                          label: 'Instagram',
                          hint: 'instagram.com/yourstudio',
                          controller: _instagram,
                          keyboardType: TextInputType.url,
                          prefixIcon: Icons.camera_alt_outlined,
                          validator: Validators.instagram,
                        ),
                        const SizedBox(height: 14),
                        StudioTextField(
                          label: 'YouTube',
                          hint: 'youtube.com/@yourstudio',
                          controller: _youtube,
                          keyboardType: TextInputType.url,
                          prefixIcon: Icons.ondemand_video_rounded,
                          validator: Validators.youtube,
                        ),
                        const SizedBox(height: 14),
                        StudioTextField(
                          label: 'Website',
                          hint: 'yourstudio.com',
                          controller: _website,
                          keyboardType: TextInputType.url,
                          prefixIcon: Icons.link_rounded,
                          validator: Validators.website,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  StudioButton(
                    label: 'Save & Enter Studio',
                    isLoading: auth.isLoading,
                    onPressed: busy ? null : _submit,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategorySelector(BuildContext context) {
    final isDark = context.isDark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.photo_camera_outlined, size: 16, color: context.accentColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Photographer Roles & Categories',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: context.textMain,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () async {
                final updated = await CategorySelectorSheet.show(
                  context,
                  initial: _selectedCategories,
                );
                if (updated != null && mounted) {
                  setState(() => _selectedCategories = updated);
                }
              },
              icon: Icon(
                _selectedCategories.isEmpty ? Icons.add_rounded : Icons.edit_rounded,
                size: 15,
                color: context.accentColor,
              ),
              label: Text(
                _selectedCategories.isEmpty ? 'Select Roles' : 'Edit Roles',
                style: TextStyle(color: context.accentColor, fontSize: 13),
              ),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_selectedCategories.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: context.innerBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: context.cardBorder),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 15, color: context.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Select your photographer roles so others can discover you.',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      color: context.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _selectedCategories.map((cat) {
              final isOperator = PhotographerCategories.isOperatorRole(cat);
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: isOperator
                      ? AppColors.sky.withValues(alpha: isDark ? 0.18 : 0.1)
                      : context.accentColor.withValues(alpha: isDark ? 0.18 : 0.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isOperator
                        ? AppColors.sky.withValues(alpha: 0.4)
                        : context.accentColor.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isOperator ? Icons.video_camera_back_outlined : Icons.camera_alt_outlined,
                      size: 12,
                      color: isOperator ? AppColors.sky : context.accentColor,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      cat,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isOperator ? AppColors.sky : context.accentColor,
                      ),
                    ),
                    const SizedBox(width: 4),
                    GestureDetector(
                      onTap: () => setState(() => _selectedCategories.remove(cat)),
                      child: Icon(
                        Icons.close_rounded,
                        size: 13,
                        color: isOperator ? AppColors.sky : context.accentColor,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
      ],
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(
        context.tr(title),
        style: GoogleFonts.plusJakartaSans(
          color: context.textMain,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
