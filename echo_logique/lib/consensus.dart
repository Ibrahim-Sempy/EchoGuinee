import 'dart:math';

import 'linguistics.dart';

/// Statuts d'une contribution dans la validation communautaire.
/// Les scores restent des indicateurs de confiance, jamais des preuves.
enum Verdict {
  correct,
  incorrect,
  variant,
  contextual,
  divergent,
  unknown,
  unintelligible,
  defective,
}

const statusLabels = {
  'nouvelle': 'Nouvelle',
  'en_attente': 'En attente de validation',
  'en_cours': 'En cours de validation',
  'validee_provisoirement': 'Validée provisoirement',
  'validee_consensus': 'Validée par consensus',
  'haute_confiance': 'Haute confiance',
  'contestee': 'Contestée',
  'a_arbitrer': 'À arbitrer',
  'rejetee': 'Rejetée',
  'corrigee': 'Corrigée',
};

const approvedStatuses = {'validee_consensus', 'haute_confiance'};
const disputedStatuses = {'contestee', 'a_arbitrer', 'rejetee', 'corrigee'};
const finalStatuses = {'validee_consensus', 'haute_confiance', 'rejetee'};

/// Tous les seuils du moteur. Aucun seuil n'est codé en dur ailleurs :
/// la configuration est persistée (table engine_meta) et versionnée afin de
/// pouvoir évoluer après expérimentation.
class ConsensusConfig {
  final int version;

  /// Évaluations indépendantes minimales et part favorable pour valider.
  final int minEvaluations;
  final double approveRatio;

  /// Haute confiance.
  final int highMinEvaluations;
  final double highRatio, highMinAcoustic;

  /// Contestation : part pondérée défavorable à partir de laquelle on conteste.
  final int contestMinEvaluations;
  final double contestRatio;

  /// Rejet : part favorable maximale avec assez d'évaluations.
  final int rejectMinEvaluations;
  final double rejectRatio;

  /// Part pondérée de variantes qui protège contre un rejet par la majorité.
  final double variantShare;

  /// Poids d'une évaluation divergente à l'aveugle (désaccord ≠ erreur).
  final double divergentFactor;

  /// Bornes du poids lié à la réputation (le poids neutre vaut 1).
  final double minWeight, maxWeight, suspectWeight;

  /// Part minimale de l'audio réellement écoutée avant de voter.
  final double minListenRatio;
  final int maxEvaluationsPerMinute;

  /// Nombre d'appareils distincts requis pour consolider un consensus.
  final int minDistinctDevices;

  /// Score acoustique en dessous duquel l'audio est jugé fragile.
  final double minAcoustic;

  /// Plafond quotidien de points de validation (la qualité prime).
  final int dailyPointCap;

  /// Arbitrage.
  final double arbiterMinReputation;
  final int arbiterMinEvaluations, arbitrationQuorum;

  /// Évaluateurs indépendants proposant la même correction pour l'accepter.
  final int correctionSupport;

  /// Nombre d'évaluations consécutives identiques jugées suspectes.
  final int suspiciousStreak;

  const ConsensusConfig({
    this.version = 1,
    this.minEvaluations = 5,
    this.approveRatio = .8,
    this.highMinEvaluations = 8,
    this.highRatio = .9,
    this.highMinAcoustic = .6,
    this.contestMinEvaluations = 3,
    this.contestRatio = .3,
    this.rejectMinEvaluations = 7,
    this.rejectRatio = .2,
    this.variantShare = .15,
    this.divergentFactor = .5,
    this.minWeight = .5,
    this.maxWeight = 1.5,
    this.suspectWeight = .25,
    this.minListenRatio = .8,
    this.maxEvaluationsPerMinute = 6,
    this.minDistinctDevices = 2,
    this.minAcoustic = .35,
    this.dailyPointCap = 30,
    this.arbiterMinReputation = .65,
    this.arbiterMinEvaluations = 10,
    this.arbitrationQuorum = 2,
    this.correctionSupport = 3,
    this.suspiciousStreak = 10,
  });

  Map<String, dynamic> toJson() => {
    'version': version,
    'minEvaluations': minEvaluations,
    'approveRatio': approveRatio,
    'highMinEvaluations': highMinEvaluations,
    'highRatio': highRatio,
    'highMinAcoustic': highMinAcoustic,
    'contestMinEvaluations': contestMinEvaluations,
    'contestRatio': contestRatio,
    'rejectMinEvaluations': rejectMinEvaluations,
    'rejectRatio': rejectRatio,
    'variantShare': variantShare,
    'divergentFactor': divergentFactor,
    'minWeight': minWeight,
    'maxWeight': maxWeight,
    'suspectWeight': suspectWeight,
    'minListenRatio': minListenRatio,
    'maxEvaluationsPerMinute': maxEvaluationsPerMinute,
    'minDistinctDevices': minDistinctDevices,
    'minAcoustic': minAcoustic,
    'dailyPointCap': dailyPointCap,
    'arbiterMinReputation': arbiterMinReputation,
    'arbiterMinEvaluations': arbiterMinEvaluations,
    'arbitrationQuorum': arbitrationQuorum,
    'correctionSupport': correctionSupport,
    'suspiciousStreak': suspiciousStreak,
  };

  /// Les clés absentes ou invalides gardent la valeur par défaut.
  factory ConsensusConfig.fromJson(Map<String, dynamic> j) {
    const d = ConsensusConfig();
    double n(String k, double fallback, {double min = 0, double max = 1e9}) {
      final v = j[k];
      return v is num && v >= min && v <= max ? v.toDouble() : fallback;
    }

    int i(String k, int fallback, {int min = 1, int max = 1000000}) {
      final v = j[k];
      return v is int && v >= min && v <= max ? v : fallback;
    }

    return ConsensusConfig(
      version: i('version', d.version),
      minEvaluations: i('minEvaluations', d.minEvaluations),
      approveRatio: n('approveRatio', d.approveRatio, min: .5, max: 1),
      highMinEvaluations: i('highMinEvaluations', d.highMinEvaluations),
      highRatio: n('highRatio', d.highRatio, min: .5, max: 1),
      highMinAcoustic: n('highMinAcoustic', d.highMinAcoustic, max: 1),
      contestMinEvaluations: i(
        'contestMinEvaluations',
        d.contestMinEvaluations,
      ),
      contestRatio: n('contestRatio', d.contestRatio, max: 1),
      rejectMinEvaluations: i('rejectMinEvaluations', d.rejectMinEvaluations),
      rejectRatio: n('rejectRatio', d.rejectRatio, max: 1),
      variantShare: n('variantShare', d.variantShare, max: 1),
      divergentFactor: n('divergentFactor', d.divergentFactor, max: 1),
      minWeight: n('minWeight', d.minWeight, max: 1),
      maxWeight: n('maxWeight', d.maxWeight, min: 1, max: 5),
      suspectWeight: n('suspectWeight', d.suspectWeight, max: 1),
      minListenRatio: n('minListenRatio', d.minListenRatio, max: 1),
      maxEvaluationsPerMinute: i(
        'maxEvaluationsPerMinute',
        d.maxEvaluationsPerMinute,
      ),
      minDistinctDevices: i('minDistinctDevices', d.minDistinctDevices),
      minAcoustic: n('minAcoustic', d.minAcoustic, max: 1),
      dailyPointCap: i('dailyPointCap', d.dailyPointCap),
      arbiterMinReputation: n(
        'arbiterMinReputation',
        d.arbiterMinReputation,
        max: 1,
      ),
      arbiterMinEvaluations: i(
        'arbiterMinEvaluations',
        d.arbiterMinEvaluations,
        min: 0,
      ),
      arbitrationQuorum: i('arbitrationQuorum', d.arbitrationQuorum),
      correctionSupport: i('correctionSupport', d.correctionSupport),
      suspiciousStreak: i('suspiciousStreak', d.suspiciousStreak),
    );
  }

  ConsensusConfig copyWith(Map<String, dynamic> changes) =>
      ConsensusConfig.fromJson({...toJson(), ...changes});

  /// Poids d'un avis selon la réputation (0..1, neutre = .5 → poids 1).
  double weightFor(double reputation) =>
      minWeight + (maxWeight - minWeight) * reputation.clamp(0, 1);
}

/// Texte comparable : NFC, minuscules, sans ponctuation ni espaces multiples.
/// Les diacritiques sont conservés : ils sont porteurs de sens en langues
/// nationales.
String comparable(String text) => nfc(text)
    .toLowerCase()
    .replaceAll(
      RegExp(
        r'[^\p{L}\p{M}\p{N}\s\-’'
        "'"
        r']',
        unicode: true,
      ),
      ' ',
    )
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool sameText(String a, String b) => comparable(a) == comparable(b);

/// Évaluation vue par le moteur.
class Vote {
  final String id, evaluator, device, mode;
  final Verdict verdict;
  final String? understood, proposal, variant;
  final int? quality; // 1 (mauvaise) à 3 (très claire)
  final double weight;
  final bool consolidated;
  const Vote({
    required this.id,
    required this.evaluator,
    required this.device,
    required this.mode,
    required this.verdict,
    required this.weight,
    this.understood,
    this.proposal,
    this.variant,
    this.quality,
    this.consolidated = false,
  });
}

class Assessment {
  final String status;
  final double confidence, acoustic;
  final double? ratio;
  final int evaluations, approvals, disputes, variants, unknown, devices;
  final List<String> flags;
  final String reason;
  final Map<String, int> divergentProposals;
  const Assessment({
    required this.status,
    required this.confidence,
    required this.acoustic,
    required this.ratio,
    required this.evaluations,
    required this.approvals,
    required this.disputes,
    required this.variants,
    required this.unknown,
    required this.devices,
    required this.flags,
    required this.reason,
    required this.divergentProposals,
  });
  Map<String, dynamic> toJson() => {
    'status': status,
    'confidence': confidence,
    'acoustic': acoustic,
    'ratio': ratio,
    'evaluations': evaluations,
    'approvals': approvals,
    'disputes': disputes,
    'variants': variants,
    'unknown': unknown,
    'devices': devices,
    'flags': flags,
    'reason': reason,
    'divergent': divergentProposals,
  };
}

/// Borne basse de Wilson : estime prudemment la part favorable.
double wilsonLower(double p, double n, {double z = 1.645}) {
  if (n <= 0) return 0;
  final a = p + z * z / (2 * n);
  final b = z * sqrt(max(0, p * (1 - p) / n + z * z / (4 * n * n)));
  return ((a - b) / (1 + z * z / n)).clamp(0, 1);
}

/// Calcule l'état d'une contribution à partir de ses évaluations.
/// [arbitration] est la décision d'arbitrage déjà tranchée
/// (`valid`, `invalid`, `variant`) ou null.
Assessment assess({
  required List<Vote> votes,
  required ConsensusConfig config,
  double? autoAcoustic,
  String? arbitration,
  bool screened = true,
  bool corrected = false,
}) {
  var approve = 0.0, dispute = 0.0, variantWeight = 0.0;
  var count = 0, approvals = 0, disputes = 0, variants = 0, unknown = 0;
  var defective = 0, unintelligible = 0, judged = 0;
  final quality = <int>[];
  final divergent = <String, int>{};
  for (final v in votes) {
    if (v.quality != null) quality.add(v.quality!);
    switch (v.verdict) {
      case Verdict.correct || Verdict.contextual:
        approve += v.weight;
        approvals++;
        count++;
      case Verdict.variant:
        approve += v.weight;
        variantWeight += v.weight;
        approvals++;
        variants++;
        count++;
      case Verdict.incorrect:
        dispute += v.weight;
        disputes++;
        count++;
      case Verdict.divergent:
        dispute += v.weight * config.divergentFactor;
        disputes++;
        count++;
        final key = comparable(v.understood ?? '');
        if (key.isNotEmpty) divergent[key] = (divergent[key] ?? 0) + 1;
      case Verdict.unknown:
        unknown++;
      case Verdict.unintelligible:
        unintelligible++;
      case Verdict.defective:
        defective++;
    }
  }
  judged = count + unintelligible + defective;
  final total = approve + dispute;
  final ratio = total == 0 ? null : approve / total;
  final humanQuality = quality.isEmpty
      ? null
      : (quality.reduce((a, b) => a + b) / quality.length - 1) / 2;
  var acoustic = switch ((autoAcoustic, humanQuality)) {
    (null, null) => .5,
    (final a?, null) => a,
    (null, final h?) => h,
    (final a?, final h?) => (a + h) / 2,
  };
  final flags = <String>[];
  if (judged > 0 && (defective + unintelligible) / judged >= .4) {
    acoustic *= .5;
    flags.add(
      defective >= unintelligible ? 'audio_defectueux' : 'peu_intelligible',
    );
  }
  if (acoustic < config.minAcoustic) flags.add('acoustique_fragile');
  final devices = {for (final v in votes) v.device}.length;
  final protectedVariant =
      total > 0 &&
      (variantWeight / total >= config.variantShare ||
          (variants >= 2 && variants / max(1, count) >= config.variantShare));
  if (protectedVariant) flags.add('variante_minoritaire');
  final clusters = divergent.values.where((n) => n >= 2).length;
  if (clusters > 0) flags.add('proposition_alternative');
  final confidence = ratio == null
      ? 0.0
      : wilsonLower(ratio, count.toDouble()) * (.85 + .15 * acoustic);

  String status, reason;
  if (arbitration != null) {
    if (arbitration == 'invalid') {
      status = 'rejetee';
      reason = 'Arbitrage : traduction non valide';
    } else {
      status = 'validee_consensus';
      reason =
          'Arbitrage : ${arbitration == 'variant' ? 'variante valide' : 'traduction valide'}';
      if (arbitration == 'variant') flags.add('variante_arbitree');
    }
  } else if (votes.isEmpty) {
    status = screened ? 'en_attente' : 'nouvelle';
    reason = 'Aucune évaluation';
  } else if (count >= config.rejectMinEvaluations &&
      ratio != null &&
      ratio <= config.rejectRatio &&
      !protectedVariant &&
      clusters == 0) {
    status = 'rejetee';
    reason = 'Rejet par la communauté';
  } else if (clusters > 0 && count >= config.contestMinEvaluations) {
    status = 'a_arbitrer';
    reason = 'Une alternative est proposée par plusieurs évaluateurs';
  } else if (count >= config.contestMinEvaluations &&
      ratio != null &&
      1 - ratio >= config.contestRatio) {
    status = count >= config.minEvaluations ? 'a_arbitrer' : 'contestee';
    reason = 'Désaccord entre évaluateurs';
  } else if (count >= config.minEvaluations &&
      ratio != null &&
      ratio >= config.approveRatio) {
    if (devices < config.minDistinctDevices) {
      status = 'validee_provisoirement';
      reason = 'Consensus local, en attente de consolidation';
    } else if (count >= config.highMinEvaluations &&
        ratio >= config.highRatio &&
        acoustic >= config.highMinAcoustic &&
        !flags.contains('audio_defectueux')) {
      status = 'haute_confiance';
      reason = 'Consensus élevé et audio clair';
    } else {
      status = 'validee_consensus';
      reason = 'Consensus communautaire';
    }
  } else if (count >= config.minEvaluations) {
    status = 'a_arbitrer';
    reason = 'Consensus insuffisant malgré assez d’évaluations';
  } else {
    status = 'en_cours';
    reason = 'Évaluations insuffisantes';
  }
  if (corrected && disputedStatuses.contains(status) && status != 'rejetee') {
    status = 'corrigee';
    reason = 'Une correction a été acceptée';
  }
  return Assessment(
    status: status,
    confidence: double.parse(confidence.toStringAsFixed(4)),
    acoustic: double.parse(acoustic.toStringAsFixed(4)),
    ratio: ratio == null ? null : double.parse(ratio.toStringAsFixed(4)),
    evaluations: count,
    approvals: approvals,
    disputes: disputes,
    variants: variants,
    unknown: unknown,
    devices: devices,
    flags: flags,
    reason: reason,
    divergentProposals: divergent,
  );
}
