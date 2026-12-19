import { getNombreVisible } from '@/modules/ganadero/explotacion/application/queries/getNombreVisible'
import { LoginForm } from './LoginForm'

// Página de servidor: obtiene el nombre a mostrar (el de la explotación o "RuralGest") antes de
// pintar el formulario, que es de cliente.
export default async function LoginPage() {
  const nombre = await getNombreVisible()
  return <LoginForm nombre={nombre} />
}
