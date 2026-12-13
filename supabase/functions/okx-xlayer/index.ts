// Intermediário entre o app e a API de dados da X Layer, da OKX.
//
// Por que existe: a OKX recusa chamadas feitas do navegador por qualquer site
// que não seja o dela (a verificação de CORS barra), e a API exige uma chave
// assinada. Esta função recebe só o endereço público da carteira, consulta a
// OKX com a chave guardada nos segredos do projeto e devolve as transferências
// de tokens.
//
// A chave é de desenvolvedor e só lê dados públicos da blockchain: não dá
// acesso a conta nem a dinheiro de ninguém. Mesmo assim fica nos segredos do
// Supabase, nunca no app nem no repositório:
//
//   OKX_API_KEY, OKX_SECRET_KEY, OKX_PASSPHRASE
//
// Só quem está logado no app chama a função: o Supabase confere o token de
// sessão antes de rodar (verify_jwt, o padrão).

const HOST = "https://web3.okx.com";
const CAMINHO = "/api/v5/xlayer/address/token-transaction-list";
const POR_PAGINA = 50;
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

async function assinar(segredo: string, texto: string): Promise<string> {
  const chave = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(segredo),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const assinatura = await crypto.subtle.sign(
    "HMAC",
    chave,
    new TextEncoder().encode(texto),
  );
  return btoa(String.fromCharCode(...new Uint8Array(assinatura)));
}

type Transferencia = {
  txId: string;
  time: number;
  from: string;
  to: string;
  amount: string;
  symbol: string;
  token: string;
};

async function pagina(
  endereco: string,
  numero: number,
  credenciais: { chave: string; segredo: string; frase: string },
): Promise<{ lista: Transferencia[]; totalDePaginas: number }> {
  const consulta = new URLSearchParams({
    chainShortName: "xlayer",
    address: endereco,
    protocolType: "token_20",
    limit: String(POR_PAGINA),
    page: String(numero),
  });
  const caminho = `${CAMINHO}?${consulta}`;
  const carimbo = new Date().toISOString();
  const assinatura = await assinar(
    credenciais.segredo,
    `${carimbo}GET${caminho}`,
  );

  const r = await fetch(`${HOST}${caminho}`, {
    headers: {
      "OK-ACCESS-KEY": credenciais.chave,
      "OK-ACCESS-SIGN": assinatura,
      "OK-ACCESS-PASSPHRASE": credenciais.frase,
      "OK-ACCESS-TIMESTAMP": carimbo,
    },
  });
  const corpo = await r.json().catch(() => null);
  if (!r.ok || corpo?.code !== "0") {
    throw new Error(
      `OKX respondeu ${r.status}: ${corpo?.msg || corpo?.code || "sem detalhes"}`,
    );
  }

  const dados = corpo.data?.[0] ?? {};
  const lista = (dados.transactionList ?? []).map(
    (t: Record<string, unknown>) => ({
      txId: String(t.txId ?? ""),
      time: Number(t.transactionTime ?? 0),
      from: String(t.from ?? "").toLowerCase(),
      to: String(t.to ?? "").toLowerCase(),
      amount: String(t.amount ?? "0"),
      symbol: String(t.symbol ?? ""),
      token: String(t.tokenContractAddress ?? "").toLowerCase(),
    }),
  );
  return { lista, totalDePaginas: Number(dados.totalPage ?? 1) || 1 };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return resposta({ erro: "Use POST." }, 405);

  const credenciais = {
    chave: Deno.env.get("OKX_API_KEY") ?? "",
    segredo: Deno.env.get("OKX_SECRET_KEY") ?? "",
    frase: Deno.env.get("OKX_PASSPHRASE") ?? "",
  };
  if (!credenciais.chave || !credenciais.segredo || !credenciais.frase) {
    return resposta(
      { erro: "A chave da OKX ainda não foi cadastrada nos segredos do Supabase." },
      503,
    );
  }

  const pedido = await req.json().catch(() => ({}));
  const endereco = String(pedido?.address ?? "").trim().toLowerCase();
  if (!/^0x[0-9a-f]{40}$/.test(endereco)) {
    return resposta({ erro: "Endereço inválido." }, 400);
  }

  try {
    const todas: Transferencia[] = [];
    let total = 1;
    for (let n = 1; n <= Math.min(total, MAX_PAGINAS); n++) {
      const { lista, totalDePaginas } = await pagina(endereco, n, credenciais);
      todas.push(...lista);
      total = totalDePaginas;
      if (lista.length < POR_PAGINA) break;
    }
    return resposta({ transfers: todas });
  } catch (e) {
    return resposta({ erro: String((e as Error).message ?? e) }, 502);
  }
});
