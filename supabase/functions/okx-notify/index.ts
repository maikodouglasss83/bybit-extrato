// Confere as carteiras OKX Pay de quem ligou os avisos e manda uma
// notificação para cada compra nova no cartão.
//
// Roda pelo agendador do banco (pg_cron), a cada poucos minutos. A função é
// pública de propósito, para o agendador não precisar guardar segredo: chamá-la
// só faz conferir carteiras e avisar compras novas, e cada carteira é
// conferida no máximo uma vez a cada INTERVALO — chamar mais vezes não gasta
// mais da cota da OKX nem repete aviso.
//
// O que fica guardado para isso, na tabela avisos_okx: o endereço público da
// carteira (só permite ler, nunca mexer), a inscrição de notificação do
// navegador e as compras já avisadas. Nada da Bybit passa por aqui.

import { createClient } from "npm:@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";

import {
  CARTAO_OKX,
  credenciaisDoAmbiente,
  paginaDeTransferencias,
} from "../_shared/okx.ts";

/// Quantas compras avisadas cada linha lembra. Mais que uma página da OKX.
const LEMBRAR = 200;

/// Menor espaço entre duas conferências da mesma carteira.
const INTERVALO_MS = 4 * 60 * 1000;

type Linha = {
  user_id: string;
  endereco: string;
  inscricao: webpush.PushSubscription;
  avisadas: string[] | null;
  verificado_em: string | null;
};

async function cotacao(): Promise<number | null> {
  try {
    const r = await fetch("https://economia.awesomeapi.com.br/json/last/USD-BRL");
    const j = await r.json();
    const v = Number(j?.USDBRL?.bid);
    return v > 0 ? v : null;
  } catch {
    return null;
  }
}

function valor(dolares: number, taxa: number | null): string {
  if (taxa == null) return `US$ ${dolares.toFixed(2).replace(".", ",")}`;
  return `R$ ${(dolares * taxa).toFixed(2).replace(".", ",")}`;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Use POST.", { status: 405 });

  const credenciais = credenciaisDoAmbiente();
  const publica = Deno.env.get("VAPID_PUBLIC_KEY") ?? "";
  const privada = Deno.env.get("VAPID_PRIVATE_KEY") ?? "";
  if (!credenciais || !publica || !privada) {
    return new Response("faltam segredos", { status: 503 });
  }
  webpush.setVapidDetails("https://maikodouglasss83.github.io", publica, privada);

  const banco = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );
  const { data, error } = await banco
    .from("avisos_okx")
    .select("user_id, endereco, inscricao, avisadas, verificado_em");
  if (error) return new Response(error.message, { status: 500 });

  const linhas = (data ?? []) as Linha[];
  let taxa: number | null | undefined;
  let enviadas = 0;
  const falhas: string[] = [];

  for (const linha of linhas) {
    const ultima = linha.verificado_em ? Date.parse(linha.verificado_em) : 0;
    if (Date.now() - ultima < INTERVALO_MS) continue;
    await banco.from("avisos_okx")
      .update({ verificado_em: new Date().toISOString() })
      .eq("user_id", linha.user_id);

    try {
      const endereco = linha.endereco.toLowerCase();
      const { lista } = await paginaDeTransferencias(endereco, 1, credenciais);
      const compras = lista.filter((t) =>
        t.from === endereco && t.to === CARTAO_OKX
      );

      // Primeira passada: só aprende o que já existe, sem avisar o passado.
      const jaVistas = linha.avisadas;
      if (jaVistas == null) {
        await banco.from("avisos_okx")
          .update({ avisadas: compras.map((c) => c.txId).slice(0, LEMBRAR) })
          .eq("user_id", linha.user_id);
        continue;
      }

      const novas = compras.filter((c) => !jaVistas.includes(c.txId));
      if (novas.length === 0) continue;

      taxa ??= await cotacao();
      const total = novas.reduce((s, c) => s + Number(c.amount), 0);
      const aviso = novas.length === 1
        ? {
          title: "Nova compra no cartão OKX",
          body: `${valor(Number(novas[0].amount), taxa)}. Toque para dar nome e categoria.`,
        }
        : {
          title: `${novas.length} compras novas no cartão OKX`,
          body: `${valor(total, taxa)} no total. Toque para dar nome e categoria.`,
        };

      try {
        await webpush.sendNotification(
          linha.inscricao,
          JSON.stringify({ ...aviso, tag: "okx-compra" }),
        );
        enviadas++;
      } catch (e) {
        const status = (e as { statusCode?: number }).statusCode;
        // Inscrição vencida ou cancelada no aparelho: não adianta insistir.
        if (status === 404 || status === 410) {
          await banco.from("avisos_okx").delete().eq("user_id", linha.user_id);
          continue;
        }
        throw e;
      }

      await banco.from("avisos_okx")
        .update({
          avisadas: [...novas.map((c) => c.txId), ...jaVistas].slice(0, LEMBRAR),
        })
        .eq("user_id", linha.user_id);
    } catch (e) {
      falhas.push(String((e as Error).message ?? e));
    }
  }

  return new Response(
    JSON.stringify({ carteiras: linhas.length, enviadas, falhas }),
    { headers: { "Content-Type": "application/json" } },
  );
});
