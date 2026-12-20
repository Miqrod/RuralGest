import { describe, it, expect } from 'vitest'
import { calcularEdad } from '@/modules/ganadero/animales/domain/rules'

// ── Edad del animal ──────────────────────────────────────────────────────────
//
// La ficha muestra la edad junto a la fecha de nacimiento. Un animal vendido o muerto deja de
// cumplir años: se calcula hasta su fecha de salida, no hasta hoy.

describe('EVAL: Ficha — edad del animal (calcularEdad)', () => {

  it('días, meses y años', () => {
    expect(calcularEdad('2026-12-01', '2026-12-20')).toBe('19 días')
    expect(calcularEdad('2026-12-19', '2026-12-20')).toBe('1 día')
    expect(calcularEdad('2026-06-01', '2026-12-20')).toBe('6 meses')
    expect(calcularEdad('2024-12-20', '2026-12-20')).toBe('2 años')
    expect(calcularEdad('2023-06-20', '2026-12-20')).toBe('3 años y 6 meses')
  })

  it('cuenta meses de calendario: justo al cumplir años no resta un mes', () => {
    expect(calcularEdad('2024-12-20', '2026-12-20')).toBe('2 años')
    expect(calcularEdad('2024-12-20', '2026-12-19')).toBe('1 año y 11 meses')
    expect(calcularEdad('2026-01-15', '2026-02-15')).toBe('1 mes')
    expect(calcularEdad('2026-01-15', '2026-02-14')).toBe('30 días')  // 30 días sin completar el mes
  })

  it('la edad se congela en la fecha de salida: no depende de cuánto tiempo haya pasado desde', () => {
    const salida = '2025-03-10'
    expect(calcularEdad('2022-03-10', salida)).toBe('3 años')
  })

  it('el día de nacimiento: 0 días; nunca negativa', () => {
    expect(calcularEdad('2026-12-20', '2026-12-20')).toBe('0 días')
    expect(calcularEdad('2026-12-21', '2026-12-20')).toBe('0 días')
  })

  it('acepta fechas con hora (solo cuenta el día) sin desfase por zona horaria', () => {
    expect(calcularEdad('2026-12-01T23:30:00+01:00', '2026-12-02')).toBe('1 día')
  })

})
