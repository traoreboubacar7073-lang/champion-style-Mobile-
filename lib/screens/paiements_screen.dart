import 'package:flutter/material.dart';
import '../data/repository.dart';
import '../models/client.dart';
import '../models/commande.dart';
import '../models/paiement.dart';
import '../models/facture.dart';
import '../theme/app_theme.dart';
import '../theme/business_info.dart';
import '../widgets/shared_widgets.dart';
import '../services/pdf_service.dart';
import '../services/whatsapp_service.dart';

const List<String> modesPaiement = ['Espèces', 'Orange Money', 'Moov Money', 'Virement bancaire', 'Mobicash', 'Autre'];

/// Retrouve le solde restant de la facture liée à un paiement (via sa
/// référence) — permet d'afficher "Solde restant" sur le reçu généré,
/// quand un tel lien existe entre les deux.
double? _trouverSoldeParReference(String reference, List<Facture> factures) {
  if (reference.isEmpty) return null;
  final trouvees = factures.where((f) => f.id == reference);
  return trouvees.isEmpty ? null : trouvees.first.solde;
}

class PaiementsScreen extends StatefulWidget {
  const PaiementsScreen({super.key});

  @override
  State<PaiementsScreen> createState() => _PaiementsScreenState();
}

class _PaiementsScreenState extends State<PaiementsScreen> {
  final _repo = PaiementRepository();
  final _clientRepo = ClientRepository();
  List<Paiement> _paiements = [];
  List<Client> _clients = [];
  List<Facture> _factures = [];
  List<Commande> _commandes = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final paiements = await _repo.all();
    final clients = await _clientRepo.all();
    final factures = await FactureRepository().all();
    final commandes = await CommandeRepository().all();
    if (!mounted) return;
    setState(() {
      _paiements = paiements;
      _clients = clients;
      _factures = factures;
      _commandes = commandes;
      _loading = false;
    });
  }

  /// Retrouve le solde restant de la facture liée à un paiement (via sa
  /// référence) — permet d'afficher "Solde restant" sur le reçu généré,
  /// quand un tel lien existe.
  double? _soldeLie(Paiement p) {
    for (final commande in _commandes) {
      if (commande.id == p.reference) return commande.solde;
    }
    return _trouverSoldeParReference(p.reference, _factures);
  }

  void _openAdd() async {
    final result = await showAppBottomSheet<bool>(
      context,
      title: 'Enregistrer un paiement',
      child: _PaiementForm(clients: _clients, commandes: _commandes, onSaved: () => Navigator.of(context).pop(true)),
    );
    if (result == true) _load();
  }

  Future<void> _supprimerPaiement(Paiement p) async {
    final confirme = await confirmDelete(context, nom: '${p.client} — ${fmtFcfa(p.montant)}', typeElement: 'ce paiement');
    if (!confirme) return;
    await _repo.delete(p);
    _load();
  }

  Future<void> _genererRecu(Paiement p) async {
    try {
      final bytes = await PdfService.buildRecuPdf(client: p.client, montant: p.montant, date: p.date, referenceFacture: p.reference.isEmpty ? null : p.reference, soldeRestant: _soldeLie(p));
      await PdfService.shareOrDownload(bytes, 'Recu_${p.id}.pdf');
      if (!mounted) return;
      _proposerMessageWhatsapp(p);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Impossible de générer le reçu.')));
      }
    }
  }

  /// Après avoir partagé le reçu, propose d'envoyer directement un message
  /// WhatsApp au client (numéro retrouvé dans sa fiche) — même principe
  /// que pour prévenir qu'une commande est prête.
  void _proposerMessageWhatsapp(Paiement p) {
    final trouve = _clients.where((c) => c.nom == p.client);
    final telephone = trouve.isEmpty ? '' : trouve.first.tel;
    if (!WhatsappService.numeroValide(telephone)) return;

    final message = 'Bonjour ${p.client}, voici la confirmation de votre versement de ${fmtFcfa(p.montant)}'
        '${p.reference.isNotEmpty ? ' (réf. ${p.reference})' : ''} chez ${BusinessInfo.nom}. '
        'Merci de votre confiance 🙏';

    showAppBottomSheet(
      context,
      title: 'Prévenir le client',
      child: WhatsappMessageSheet(
        telephone: telephone,
        messageInitial: message,
        introTexte: 'Un message peut être envoyé au client sur WhatsApp pour accompagner le reçu',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Paiements')),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: AppColors.gold))
            : _paiements.isEmpty
                ? const EmptyState(icon: Icons.credit_card_outlined, text: 'Aucun paiement enregistré.')
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _paiements.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (ctx, i) {
                      final p = _paiements[i];
                      return AppCard(
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.client, style: TextStyle(color: context.textPrimary, fontWeight: FontWeight.w500, fontSize: 15), overflow: TextOverflow.ellipsis),
                                  Text('${p.mode} · ${p.date}', style: TextStyle(color: context.textFaint, fontSize: 12)),
                                ],
                              ),
                            ),
                            Text('+${fmtFcfa(p.montant)}', style: const TextStyle(color: AppColors.deepGreen, fontWeight: FontWeight.w700, fontSize: 13.5)),
                            const SizedBox(width: 8),
                            IconButton(
                              onPressed: () => _genererRecu(p),
                              icon: const Icon(Icons.receipt_long_outlined, size: 19, color: AppColors.gold),
                              tooltip: 'Générer un reçu',
                            ),
                            IconButton(
                              onPressed: p.reference.startsWith('CMD-') ? null : () => _supprimerPaiement(p),
                              icon: const Icon(Icons.delete_outline, size: 19, color: AppColors.rose),
                              tooltip: 'Supprimer',
                            ),
                          ],
                        ),
                      );
                    },
                  ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _openAdd,
        backgroundColor: AppColors.gold,
        child: const Icon(Icons.add, color: Colors.black),
      ),
    );
  }
}

class _PaiementForm extends StatefulWidget {
  final List<Client> clients;
  final List<Commande> commandes;
  final VoidCallback onSaved;
  const _PaiementForm({required this.clients, required this.commandes, required this.onSaved});

  @override
  State<_PaiementForm> createState() => _PaiementFormState();
}

class _PaiementFormState extends State<_PaiementForm> {
  final _repo = PaiementRepository();
  final _montantCtrl = TextEditingController();
  final _referenceCtrl = TextEditingController();
  String? _client;
  Commande? _commande;
  String _mode = 'Espèces';
  bool _saving = false;
  bool _genererRecuApres = true;

  @override
  void dispose() {
    _montantCtrl.dispose();
    _referenceCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final client = _client;
    if (_saving || client == null) return;
    final montant = double.tryParse(_montantCtrl.text.trim().replaceAll(',', '.'));
    final commande = _commande;
    void signaler(String message) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
    if (montant == null || !montant.isFinite || montant <= 0) {
      signaler('Saisis un montant positif.');
      return;
    }
    if (commande == null && widget.commandes.any((c) => c.client == client && c.solde > 0)) {
      signaler('Choisis la commande à régler.');
      return;
    }
    setState(() => _saving = true);
    late final Paiement p;
    Commande? actualisee;
    try {
      if (commande != null) {
        final resultat = await _repo.verserSurCommande(
          commandeId: commande.id, client: client, montant: montant, mode: _mode,
        );
        p = resultat.paiement;
        actualisee = resultat.commande;
      } else {
        final reference = _referenceCtrl.text.trim();
        final factures = await FactureRepository().all();
        if (reference.startsWith('CMD-') ||
            factures.any((f) => f.id == reference && f.commandeId != null)) {
          throw StateError('Sélectionne la commande dans la liste pour enregistrer ce versement.');
        }
        p = await _repo.create(client: client, montant: montant, mode: _mode,
            reference: reference);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      signaler(error is StateError ? error.message.toString() : 'Paiement non enregistré.');
      return;
    }
    if (_genererRecuApres && mounted) {
      try {
        final bytes = await PdfService.buildRecuPdf(
          client: p.client, montant: p.montant, date: p.date,
          referenceFacture: p.reference.isEmpty ? null : p.reference,
          totalVerse: actualisee?.avance,
          soldeRestant: actualisee?.solde ??
              _trouverSoldeParReference(p.reference, await FactureRepository().all()),
        );
        if (mounted) await PdfService.shareOrDownload(bytes, 'Recu_${p.id}.pdf');
      } catch (_) {
        if (mounted) signaler('Paiement enregistré. Le reçu reste disponible dans la liste.');
      }
    }
    if (mounted) widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final commandes = widget.commandes.where((c) => c.client == _client).toList();
    final commande = _commande;
    final montant = double.tryParse(_montantCtrl.text.trim().replaceAll(',', '.'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Client *', style: TextStyle(color: context.textMuted, fontSize: 12)),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          value: _client,
          dropdownColor: AppColors.surface,
          isExpanded: true,
          hint: Text('Choisir…', style: TextStyle(color: context.textFaint)),
          items: [for (final nom in widget.clients.map((c) => c.nom).toSet()) DropdownMenuItem(value: nom, child: Text(nom, style: TextStyle(color: context.textPrimary)))],
          onChanged: _saving ? null : (v) => setState(() {
            _client = v;
            _commande = null;
            _referenceCtrl.clear();
          }),
        ),
        const SizedBox(height: 14),
        if (commandes.isNotEmpty) ...[
          DropdownButtonFormField<Commande>(
            key: ValueKey(_client),
            value: commande,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Commande'),
            items: [
              for (final c in commandes)
                DropdownMenuItem(value: c, enabled: c.solde > 0,
                    child: Text('${c.id} · ${c.modele} · ${fmtFcfa(c.solde)}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _saving ? null : (c) => setState(() => _commande = c),
          ),
          if (commande != null) ...[
            const SizedBox(height: 8),
            Text('Total : ${fmtFcfa(commande.montant)} · Déjà versé : ${fmtFcfa(commande.avance)}'),
            Text('Reste à payer : ${fmtFcfa(commande.solde)}'),
            if (montant != null && montant > 0 && montant <= commande.solde)
              Text('Reste après ce versement : ${fmtFcfa(commande.solde - montant)}'),
          ],
          const SizedBox(height: 14),
        ],
        Text('Montant reçu *', style: TextStyle(color: context.textMuted, fontSize: 12)),
        const SizedBox(height: 6),
        TextField(controller: _montantCtrl, onChanged: (_) => setState(() {}), keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration()),
        const SizedBox(height: 14),
        Text('Mode de paiement', style: TextStyle(color: context.textMuted, fontSize: 12)),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          value: _mode,
          dropdownColor: AppColors.surface,
          items: [for (final m in modesPaiement) DropdownMenuItem(value: m, child: Text(m, style: TextStyle(color: context.textPrimary)))],
          onChanged: (v) => setState(() => _mode = v ?? 'Espèces'),
        ),
        const SizedBox(height: 14),
        if (commande == null) ...[
        Text('Référence (facultatif)', style: TextStyle(color: context.textMuted, fontSize: 12)),
        const SizedBox(height: 6),
        TextField(controller: _referenceCtrl, decoration: const InputDecoration(hintText: 'Ex : FA-3301')),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Checkbox(
              value: _genererRecuApres,
              onChanged: (v) => setState(() => _genererRecuApres = v ?? true),
              activeColor: AppColors.gold,
            ),
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _genererRecuApres = !_genererRecuApres),
                child: Text('Générer et partager un reçu après enregistrement', style: TextStyle(color: context.textMuted, fontSize: 12.5)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        GoldButton(label: _saving ? 'Enregistrement…' : 'Enregistrer', onPressed: _saving ? () {} : _save),
      ],
    );
  }
}
