import { PageContainer } from '@/components/layout/PageContainer'
import { listarInstalaciones } from '@/modules/ganadero/instalaciones/application/queries/listarInstalaciones'
import { getCoordenadasBase } from '@/modules/ganadero/explotacion/application/queries/getCoordenadasBase'
import { InstalacionesTable } from './InstalacionesTable'

export default async function InstalacionesConfigPage() {
  const [instalaciones, coordenadasBase] = await Promise.all([
    listarInstalaciones(),
    getCoordenadasBase(),
  ])

  return (
    <PageContainer>
      <InstalacionesTable data={instalaciones} coordenadasBase={coordenadasBase} />
    </PageContainer>
  )
}
