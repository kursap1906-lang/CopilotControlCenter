import { z } from 'zod';
import type { AnalysisRequest } from './openai.ts';

export function planningChatSchema<T extends z.ZodType>(plan: T) {
  return z.object({
    reply: z.string().trim().min(1).max(4000),
    plan: plan.nullable(),
  }).strict();
}

export function enablePlanningChat(request: AnalysisRequest): void {
  const { $defs, ...plan } = request.text.format.schema;
  request.text.format.schema = {
    type: 'object', additionalProperties: false, required: ['reply', 'plan'],
    ...($defs ? { $defs } : {}),
    properties: {
      reply: { type: 'string', minLength: 1, maxLength: 4000 },
      plan: { anyOf: [plan, { type: 'null' }] },
    },
  };
  request.text.format.name = 'team_planning_chat';
  request.instructions += '\nTRYB ROZMOWY: jesteś asystentem właściciela w chacie na stronie Copilot Control Center. '
    + 'Odpowiadaj naturalnie po polsku w reply. Dla powitań, pytań, wyjaśnień i niejasnych próśb zwróć plan=null: '
    + 'nie zmieniaj projektu, nie generuj planu bez zlecenia. Jeśli brakuje istotnych informacji, zapytaj w reply. '
    + 'Gdy właściciel wyraźnie zleca utworzenie lub poprawki Road Map albo zadań botów, wykonaj je w plan zgodnie '
    + 'z dotychczasowym schematem. Zachowaj istniejące zakresy, ID, zależności i przydziały oczekujących zadań, '
    + 'zmieniając wyłącznie żądany zakres; nie odtwarzaj planu od zera ani nie dodawaj duplikatów. '
    + 'Prośba o punkt Road Map z podtaskami oznacza jeden etap (milestone) z podaną liczbą zadań w jego tasks. '
    + 'Rozumiej potoczne sformułowania, odmianę nazw i literówki: „po Analiza Projektu”, „za analizą”, '
    + '„dodaj punkt test i dwa taski” nie wymagają technicznych ID ani komend. Liczba tasków podana przez właściciela jest wiążąca. '
    + 'Nie wymagaj minimum trzech tasków przy małej edycji istniejącego planu. '
    + 'Gdy właściciel podaje pozycję „między 1 a 2”, odczytaj punkty z kolejności team.roadmap: '
    + 'nowy etap zależy od poprzedniego, a następny planowany etap ma dodatkowo zależeć od nowego. '
    + 'Zachowaj wcześniejsze zależności, identyfikatory i wszystkie niezmieniane etapy. '
    + 'Dla kilku podtasków o tej samej roboczej nazwie nadaj rozróżnialne tytuły, np. „test — 1”, „test — 2”, '
    + 'oraz unikalne key. existingTaskId służy wyłącznie ponownemu użyciu konkretnego starego zadania. '
    + 'Nie wpisuj własnego ID do existingTaskIds ani własnego key/etapu do dependsOn. '
    + 'W reply krótko wyjaśnij konkretne zmiany i braki specjalistów. Nie twierdź, że uruchomiłeś boty, '
    + 'napisałeś kod lub wykonałeś testy. Stan zapisze serwer dopiero po walidacji całego wyniku.';
}
