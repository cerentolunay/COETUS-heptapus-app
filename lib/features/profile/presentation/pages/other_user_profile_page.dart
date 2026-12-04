import 'package:firebase_core/firebase_core.dart';
import 'package:coetus/features/verification/presentation/verification_page.dart';
import 'package:flutter/material.dart';
import 'package:coetus/features/safety/presentation/safety_widgets.dart';

import '../../../../app/theme/coetus_tokens.dart';

class OtherUserProfilePage extends StatelessWidget {
  final OtherUserProfileData profile;

  const OtherUserProfilePage({super.key, required this.profile});

  static const Color _cyan = CoetusColors.navy;
  static const Color _violet = CoetusColors.coral;
  static const Color _green = CoetusColors.success;
  static const Color _textMuted = CoetusColors.muted;
  static const Color _textSoft = CoetusColors.body;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CoetusColors.oat,
      body: SafetyScope(
        builder: (context, state) {
          if (state == null || !state.canInteract(profile.id)) {
            return SafeArea(
              child: Column(
                children: [
                  _buildHeader(context),
                  const Expanded(
                    child: Center(
                      child: Text('Bu profil şu anda görüntülenemiyor.'),
                    ),
                  ),
                ],
              ),
            );
          }
          return Container(
            color: CoetusColors.oat,
            child: SafeArea(
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(child: _buildHeader(context)),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
                    sliver: SliverList.list(
                      children: [
                        _buildHero(),
                        if (Firebase.apps.isNotEmpty) ...[
                          const SizedBox(height: 18),
                          _SectionCard(
                            title: 'Çalışmalar',
                            icon: Icons.verified_outlined,
                            child: VerifiedSkillsPanel(ownerId: profile.id),
                          ),
                        ],
                        const SizedBox(height: 18),
                        _SectionCard(
                          title: 'Hakkında',
                          icon: Icons.notes_outlined,
                          child: Text(
                            profile.bio.trim().isEmpty
                                ? 'Bu kullanıcı henüz bio eklememiş.'
                                : profile.bio,
                            style: const TextStyle(
                              color: _textSoft,
                              fontSize: 14,
                              height: 1.55,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        _SectionCard(
                          title: 'Öğretir',
                          icon: Icons.school_outlined,
                          child: _SkillWrap(
                            skills: profile.teachSkills,
                            emptyText: 'Henüz öğreteceği yetenek eklememiş.',
                            accent: _cyan,
                          ),
                        ),
                        const SizedBox(height: 14),
                        _SectionCard(
                          title: 'Öğrenmek istiyor',
                          icon: Icons.gps_fixed,
                          child: _SkillWrap(
                            skills: profile.learnSkills,
                            emptyText: 'Henüz Öğrenmek istediği yetenek yok.',
                            accent: _violet,
                          ),
                        ),
                        if (profile.matchReason.trim().isNotEmpty) ...[
                          const SizedBox(height: 14),
                          _SectionCard(
                            title: 'Neden önerildi',
                            icon: Icons.auto_awesome_outlined,
                            child: Text(
                              profile.matchReason,
                              style: const TextStyle(
                                color: _textSoft,
                                fontSize: 14,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 18, 8),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back, color: CoetusColors.navyInk),
          ),
          const SizedBox(width: 4),
          const Expanded(
            child: Text(
              'Profil Detayı',
              style: TextStyle(
                color: CoetusColors.navyInk,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          SafetyMenu(userId: profile.id),
        ],
      ),
    );
  }

  Widget _buildHero() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: CoetusColors.card,
        borderRadius: BorderRadius.circular(28),
        boxShadow: CoetusShadow.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [_violet, _cyan]),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: profile.photoUrl?.trim().isNotEmpty == true
                        ? Image.network(
                            profile.photoUrl!,
                            fit: BoxFit.cover,
                            width: 64,
                            height: 64,
                            errorBuilder: (_, error, stack) => _initials(),
                          )
                        : _initials(),
                  ),
                  Positioned(
                    right: -8,
                    bottom: -8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: CoetusPalette.lime,
                        border: Border.all(
                          color: CoetusPalette.cream,
                          width: 2,
                        ),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Text(
                        profile.compatibilityAvailable
                            ? '%${profile.matchScore.clamp(0, 100)}'
                            : 'Yeni',
                        style: const TextStyle(
                          color: CoetusPalette.purple,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            profile.name,
                            style: const TextStyle(
                              color: CoetusColors.navyInk,
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              height: 1.15,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (profile.username.isNotEmpty)
                      Text(
                        '@${profile.username}',
                        style: const TextStyle(color: CoetusPalette.purple),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(
                          Icons.location_on_outlined,
                          color: _textMuted,
                          size: 16,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            profile.location.trim().isEmpty
                                ? 'Konum belirtilmedi'
                                : profile.location,
                            style: const TextStyle(
                              color: _textMuted,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _MetricPill(
                label: '%${profile.trustScore} güven',
                icon: Icons.shield_outlined,
                color: _green,
              ),
              if (profile.compatibilityAvailable)
                _MetricPill(
                  label: '%${profile.matchScore.clamp(0, 100)} uyum',
                  icon: Icons.auto_awesome_outlined,
                  color: _cyan,
                ),
              _MetricPill(
                label: '${profile.creditsRequired} token',
                icon: Icons.bolt_outlined,
                color: _violet,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _initials() => Center(
    child: Text(
      profile.initials,
      style: const TextStyle(
        color: CoetusPalette.cream,
        fontSize: 21,
        fontWeight: FontWeight.w900,
      ),
    ),
  );
}

class OtherUserProfileData {
  final String id;
  final String name;
  final String location;
  final String bio;
  final int trustScore;
  final bool verified;
  final int matchScore;
  final String? photoUrl;
  final String username;
  final bool? hasCompatibilityScore;
  bool get compatibilityAvailable => hasCompatibilityScore ?? matchScore > 0;
  final int creditsRequired;
  final String matchReason;
  final List<OtherUserSkillData> teachSkills;
  final List<OtherUserSkillData> learnSkills;

  const OtherUserProfileData({
    this.username = '',
    required this.id,
    required this.name,
    required this.location,
    required this.bio,
    required this.trustScore,
    required this.verified,
    this.matchScore = 0,
    this.photoUrl,
    this.hasCompatibilityScore,
    this.creditsRequired = 0,
    this.matchReason = '',
    this.teachSkills = const [],
    this.learnSkills = const [],
  });

  String get initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .toList();
    if (parts.isEmpty) return '?';
    return parts.map((part) => part[0].toUpperCase()).join();
  }
}

class OtherUserSkillData {
  final String name;
  final String category;
  final int? level;
  final bool verified;
  final int peerApprovalCount;

  const OtherUserSkillData({
    required this.name,
    this.category = '',
    this.peerApprovalCount = 0,
    this.level,
    this.verified = false,
  });
}

class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;

  const _SectionCard({
    required this.title,
    required this.icon,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: CoetusColors.card,
        borderRadius: BorderRadius.circular(22),
        boxShadow: CoetusShadow.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: OtherUserProfilePage._cyan, size: 17),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  color: CoetusColors.navyInk,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _SkillWrap extends StatelessWidget {
  final List<OtherUserSkillData> skills;
  final String emptyText;
  final Color accent;

  const _SkillWrap({
    required this.skills,
    required this.emptyText,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    if (skills.isEmpty) {
      return Text(
        emptyText,
        style: const TextStyle(color: OtherUserProfilePage._textMuted),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: skills.map((skill) {
        final meta = [
          if (skill.category.trim().isNotEmpty) skill.category,
          if (skill.level != null) 'Seviye ${skill.level}/7',
        ].join(' - ');

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: accent.withValues(alpha: 0.26)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                skill.name,
                style: const TextStyle(
                  color: CoetusColors.navyInk,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  meta,
                  style: const TextStyle(
                    color: OtherUserProfilePage._textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _MetricPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;

  const _MetricPill({
    required this.label,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
