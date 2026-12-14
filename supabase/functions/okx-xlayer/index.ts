// Intermediário entre o app e a API de dados da X Layer, da OKX.
//
// Por que existe: a OKX recusa chamadas feitas do navegador por qualquer site
// que não seja o dela (a verificação de CORS barra), e a API exige uma chave
// assinada. Esta função recebe só o endereço público da carteira, consulta a
// OKX com a chave guardada nos segredos do projeto e devolve as transferências
// de tokens.
//
// Só quem está logado no app chama a função: o Supabase confere o token de
// sessão antes de rodar (verify_jwt, o padrão).

import {
  credenciaisDoAmbiente,
  enderecoValido,
  paginaDeTransferencias,
  POR_PAGINA,
  type Transferencia,
} from "../_shared/okx.ts";

const MAX_PAGINAS = 20;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function resposta(corpo: unknown, status = 200): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return resposta({ erro: "Use POST." }, 405);

  const credenciais = credenciaisDoAmbiente();
  if (!credenciais) {
    return resposta(
      { erro: "A chave da OKX ainda não foi cadastrada nos segredos do Supabase." },
      503,
    );
  }

  const pedido = await req.json().catch(() => ({}));
  const endereco = String(pedido?.address ?? "").trim().toLowerCase();
  if (!enderecoValido(endereco)) {
    return resposta({ erro: "Endereço inválido." }, 400);
  }

  try {
    const todas: Transferencia[] = [];
    let total = 1;
    for (let n = 1; n <= Math.min(total, MAX_PAGINAS); n++) {
      const { lista, totalDePaginas } = await paginaDeTransferencias(
        endereco,
        n,
        credenciais,
      );
      todas.push(...lista);
      total = totalDePaginas;
      if (lista.length < POR_PAGINA) break;
    }
    return resposta({ transfers: todas });
  } catch (e) {
    return resposta({ erro: String((e as Error).message ?? e) }, 502);
  }
});
