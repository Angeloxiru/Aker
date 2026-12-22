// Marca: dois leões de costas, o sol entre eles e a linha do horizonte.
const outline = 'M12 44C8 33 14 27 25 27C27 27 28 25 28 21C28 10 34 4 42 4C46 4 48 6 50 9L56 14C58 16 58 19 55 20L51 21C51 24 50 26 47 27C51 32 50 36 51 40H61C64 40 65 42 65 44'
const lion = outline + 'M44 5C38 10 38 20 47 27M41 9C43 6 46 7 46 10M28 21C29 30 34 35 40 36V44M31 44C31 36 26 33 20 35M31 41H22'
const draw = (d) => `<path d="${d}"/><path d="${d}" transform="scale(-1 1)"/><circle cx="0" cy="25" r="8"/><path d="M-70 44H70M-44 49H44"/>`
export const markPaths = draw(lion)
// Só o contorno e a juba, para tamanhos pequenos.
export const markSmall = draw(outline + 'M44 5C38 10 38 20 47 27')
