import 'package:flutter/material.dart';

import '../../app_state.dart';
import '../../theme.dart';
import '../../util/format.dart';
import 'common.dart';

/// Cartão do OKX Pay: cadastrar a carteira e acompanhar a leitura.
///
/// Só o endereço público é pedido. Ele permite ler a carteira na blockchain,
/// mas não mexer nela — e o cartão diz isso, para ninguém colar a frase de
/// recuperação achando que é o que se espera.
class OkxCard extends StatefulWidget {
  const OkxCard({super.key, required this.state});

  final AppState state;

  @override
  State<OkxCard> createState() => _OkxCardState();
}

class _OkxCardState extends State<OkxCard> {
  final _controller = TextEditingController();
  bool _editando = false;
  bool _salvando = false;
  String? _erro;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _salvar() async {
    setState(() {
      _salvando = true;
      _erro = null;
    });
    final problema = await widget.state.salvarCarteiraOkx(_controller.text);
    if (!mounted) return;
    setState(() {
      _salvando = false;
      _erro = problema;
      // Endereço aceito: mesmo com erro na leitura, ele ficou guardado.
      if (widget.state.okxAddress != null) _editando = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final tones = context.tones;
    final endereco = state.okxAddress;
    final mostrandoCampo = endereco == null || _editando;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel('Cartão OKX Pay'),
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.credit_card_rounded,
                    color: AppColors.accent, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      endereco == null ? 'Não conectado' : 'Carteira conectada',
                      style: context.texts.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      endereco == null
                          ? 'Lê as compras do cartão na blockchain X Layer'
                          : '${endereco.substring(0, 6)}…'
                              '${endereco.substring(endereco.length - 4)}'
                              ' · ${state.okxCount} movimentações',
                      style: context.texts.bodySmall,
                    ),
                  ],
                ),
              ),
              if (endereco != null && !_editando)
                IconButton(
                  tooltip: 'Ler de novo',
                  onPressed: state.okxSyncing ? null : state.sincronizarOkx,
                  icon: state.okxSyncing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                ),
            ],
          ),
          if (endereco != null && !_editando && state.okxLastSync != null) ...[
            const SizedBox(height: 10),
            Text(
              'Lida às ${fmtTime(state.okxLastSync!)}. A blockchain mostra a '
              'compra quando ela liquida, uns 2 dias depois, e sem o nome da '
              'loja: toque e segure a compra para dar nome e categoria.',
              style: context.texts.bodySmall,
            ),
          ],
          if (endereco != null && !_editando) ...[
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Avisar quando chegar compra'),
              subtitle: Text(
                state.situacaoDosAvisos == 'sem-suporte'
                    ? 'No iPhone, funciona com o app adicionado à Tela de Início.'
                    : 'Uma notificação neste aparelho a cada compra nova, para '
                        'você dar nome e categoria.',
                style: context.texts.bodySmall,
              ),
              value: state.okxAvisos == true,
              onChanged: state.okxAvisosMudando
                  ? null
                  : (ligar) async {
                      setState(() => _erro = null);
                      if (ligar) {
                        final problema = await state.ativarAvisosOkx();
                        if (mounted && problema != null) {
                          setState(() => _erro = problema);
                        }
                      } else {
                        await state.desativarAvisosOkx();
                      }
                    },
            ),
          ],
          if (mostrandoCampo) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Endereço da carteira (0x…)',
                hintText: '0x0000…',
              ),
              onSubmitted: (_) => _salvar(),
            ),
            const SizedBox(height: 8),
            Text(
              'No app da OKX: Pay › Receber › rede X Layer. Cole só o '
              'endereço público. Nunca cole a frase de recuperação nem '
              'chave privada: com elas dá para levar o seu dinheiro.',
              style: context.texts.bodySmall,
            ),
          ],
          if ((_erro ?? state.okxError) case final erro?) ...[
            const SizedBox(height: 12),
            Text(erro,
                style: context.texts.bodySmall?.copyWith(color: tones.negative)),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (mostrandoCampo)
                FilledButton(
                  onPressed: _salvando ? null : _salvar,
                  child: Text(_salvando ? 'Lendo…' : 'Conectar carteira'),
                ),
              if (_editando)
                TextButton(
                  onPressed: () => setState(() {
                    _editando = false;
                    _erro = null;
                  }),
                  child: const Text('Cancelar'),
                ),
              if (endereco != null && !_editando) ...[
                OutlinedButton(
                  onPressed: () => setState(() {
                    _editando = true;
                    _controller.text = endereco;
                  }),
                  child: const Text('Trocar endereço'),
                ),
                TextButton(
                  onPressed: () => state.removerCarteiraOkx(),
                  child: const Text('Desconectar'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
