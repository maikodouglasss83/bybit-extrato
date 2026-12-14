// Consulta à API de dados da X Layer, da OKX, usada pelas duas funções:
// okx-xlayer (o app pede) e okx-notify (o agendador confere sozinho).
//
// A chave fica nos segredos do projeto: OKX_API_KEY, OKX_SECRET_KEY e
// OKX_PASSPHRASE. É de desenvolvedor e só lê dados públicos da blockchain.

const HOST = "https://web3.okx.com";
const CAMINHO = "/api/v5/xlayer/address/token-transaction-list";
export const POR_PAGINA = 50;

/// Para onde vai o dinheiro de cada compra no cartão, na liquidação.
export const CARTAO_OKX = "0x2ad3901f1386abf3e784566124adfb8bb0c42b35";

export type Credenciais = { chave: string; segredo: string; frase: string };

export type Transferencia = {
  txId: string;
  time: number;
  from: string;
  to: string;
  amount: string;
  symbol: string;
  token: string;
};

export function credenciaisDoAmbiente(): Credenciais | null {
  const c = {
    chave: Deno.env.get("OKX_API_KEY") ?? "",
    segredo: Deno.env.get("OKX_SECRET_KEY") ?? "",
    frase: Deno.env.get("OKX_PASSPHRASE") ?? "",
  };
  return c.chave && c.segredo && c.frase ? c : null;
}

export const enderecoValido = (e: string) => /^0x[0-9a-f]{40}$/.test(e);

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

/// Uma página de transferências, das mais recentes para as mais antigas.
export async function paginaDeTransferencias(
  endereco: string,
  numero: number,
  credenciais: Credenciais,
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
