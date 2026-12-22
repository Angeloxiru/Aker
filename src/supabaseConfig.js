// Dados PÚBLICOS do projeto (Supabase > Project Settings > API Keys).
// A chave publicável pode ficar no código: o banco é que controla o acesso.
// NUNCA coloque aqui a chave secreta (secret / service_role).
export const SUPABASE_URL = import.meta.env.VITE_SUPABASE_URL || ''
export const SUPABASE_KEY = import.meta.env.VITE_SUPABASE_KEY || ''
