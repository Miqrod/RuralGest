import { PageContainer } from '@/components/layout/PageContainer'
import { getExplotacion } from '@/modules/ganadero/explotacion/application/queries/getExplotacion'
import { getCoordenadasBase } from '@/modules/ganadero/explotacion/application/queries/getCoordenadasBase'
import { FormExplotacion } from './FormExplotacion'

export default async function ExplotacionPage() {
  const [{ explotacion }, coordenadasBase] = await Promise.all([getExplotacion(), getCoordenadasBase()])

  return (
    <PageContainer>
      <FormExplotacion explotacion={explotacion} coordenadasBase={coordenadasBase} />
    </PageContainer>
  )
}
