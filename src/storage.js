import { createClient } from "@supabase/supabase-js";

const url = import.meta.env.VITE_SUPABASE_URL;
const anon = import.meta.env.VITE_SUPABASE_ANON_KEY;
const supabase = url && anon ? createClient(url, anon) : null;

function requireSupabase() {
  if (!supabase) {
    throw new Error(
      "Supabase não configurado. Crie o arquivo .env com VITE_SUPABASE_URL e VITE_SUPABASE_ANON_KEY (veja o README)."
    );
  }
  return supabase;
}

/** A sessão venceu ou foi encerrada no servidor (por exemplo, depois de trocar as senhas). */
export class SessionExpiredError extends Error {
  constructor() {
    super("Sua sessão expirou. Entre de novo.");
    this.name = "SessionExpiredError";
  }
}

function check(error) {
  if (!error) return;
  if (error.code === "28000" || /sessao_invalida/.test(error.message || "")) throw new SessionExpiredError();
  throw error;
}

/**
 * Dados do time: ficam no Supabase e só são lidos e gravados com uma sessão válida.
 * Quem confere as senhas é o banco (função hub_login); o app nunca vê as senhas.
 */
export const teamApi = {
  async login(nick, senha) {
    const { data, error } = await requireSupabase().rpc("hub_login", { p_nick: nick, p_senha: senha });
    if (error) throw error;
    if (data?.error) throw new Error(data.error);
    return data; // { token, nick, playerId, admin }
  },

  async logout(token) {
    if (!token || !supabase) return;
    await supabase.rpc("hub_logout", { p_token: token });
  },

  async get(token, key) {
    const { data, error } = await requireSupabase().rpc("hub_ler", { p_token: token, p_key: key });
    check(error);
    return data; // texto ou null
  },

  async set(token, key, value) {
    const { error } = await requireSupabase().rpc("hub_gravar", { p_token: token, p_key: key, p_value: value });
    check(error);
  },
};

/** Dados deste dispositivo (a sessão de login), no localStorage. */
export const deviceStorage = {
  get: (key) => localStorage.getItem(key),
  set: (key, value) => localStorage.setItem(key, value),
  delete: (key) => localStorage.removeItem(key),
};
