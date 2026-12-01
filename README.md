# ITIL 5 · Quiz di autoverifica

Quiz di 15 domande in stile esame ITIL Foundation (Version 5), usato nel corso interno Nimbus Reply.
Pagina statica, nessuna dipendenza da installare: funziona da telefono e da PC.

| File | Cosa fa |
|---|---|
| `index.html` | Il quiz. All'inizio chiede il nome; a fine quiz salva il risultato su Supabase. |
| `admin.html` | Dashboard dei risultati, protetta da email e password (Supabase Auth). |
| `classifica.html` | Classifiche (quiz, caso reale, finale) da proiettare in aula, con lo stesso login della dashboard. |
| `config.js` | URL del progetto Supabase e anon key, usati da entrambe le pagine. |
| `supabase/setup.sql` | Tabella `quiz_results` e permessi (RLS): il quiz può solo scrivere, solo gli admin leggono. |
| `caso/` | Esercizio individuale sul caso reale (quattro missioni), con il suo QR `caso/qr.png`. |

## Configurare Supabase (una volta)

1. Crea un progetto su [supabase.com](https://supabase.com).
2. **SQL Editor** → incolla ed esegui `supabase/setup.sql`.
3. **Authentication → Sign In / Providers**: disattiva *Allow new users to sign up*.
4. **Authentication → Users → Add user → Create new user**: la tua email e una password, con *Auto Confirm User* attivo.
5. **SQL Editor** → rendi admin quell'utente:
   ```sql
   insert into public.quiz_admins (user_id) select id from auth.users where email = 'LA-TUA-EMAIL';
   ```
6. **Project Settings → API**: copia *Project URL* e la chiave *anon public* in `config.js`, poi fai commit e push.

La dashboard è su `https://<utente>.github.io/itil5-quiz/admin.html`.
Senza la configurazione in `config.js` il quiz funziona lo stesso, ma non salva i risultati.
La anon key è pubblica per scelta di Supabase: chi la conosce può solo inserire risultati, non leggerli.

## Pubblicazione su GitHub Pages

1. Crea un repository (es. `itil5-quiz`) e carica `index.html` e questo `README.md` nella root.
2. In **Settings → Pages**: *Source* = `Deploy from a branch`, branch `main`, cartella `/ (root)`.
3. Dopo un minuto il quiz è online su `https://<utente>.github.io/itil5-quiz/`.

Nota: GitHub Pages su un repository **privato** richiede un piano a pagamento (Pro, Team o Enterprise). Con un account gratuito il repository deve essere pubblico; il quiz non contiene dati di clienti.

## Modificare le domande

Le domande sono nell'array `QS` dentro `index.html`. Ogni domanda ha:

- `cat`: categoria mostrata come etichetta
- `q`: testo della domanda
- `list` (facoltativo): affermazioni numerate per le domande «quali due sono corrette»
- `o`: le 4 opzioni
- `a`: indice della risposta corretta (0 = A, 1 = B, 2 = C, 3 = D)
- `e`: spiegazione mostrata dopo la risposta

Se cambi il numero di domande, aggiorna anche `grid-template-columns: repeat(15, 1fr)` nella classe `.rail`.

## Caso reale (`caso/`)

Esercizio individuale della seconda parte pratica: quattro missioni sul caso di migrazione presentato in aula
(ciclo di vita, relazioni e valore, flusso del valore, principi e miglioramento), 29 domande, circa 8 minuti.
Online su `https://<utente>.github.io/itil5-quiz/caso/`. `caso/qr.png` è il QR di quell'indirizzo, già nelle slide.

- Le missioni sono nell'array `MISSIONS` dentro `caso/index.html`. Tre tipi di domanda:
  - scelta singola: `s` (situazione), `o` (opzioni), `a` (indice della risposta giusta), `e` (spiegazione);
  - `type: "order"`: `steps` già nell'ordine giusto, la pagina li mescola;
  - `type: "match"` (abbina le card): `labels` (es. le attività del ciclo di vita) e `cards` nello stesso ordine,
    cioè `cards[i]` va su `labels[i]`; `notes[i]` è la spiegazione mostrata dopo la verifica. Ogni abbinamento vale un punto.
- All'inizio chiede il nome (lo stesso campo del quiz, già compilato se l'hai fatto) e a fine esercizio salva il risultato
  su Supabase con `quiz_id = "itil5-caso"`. Nella dashboard `admin.html` scegli «Caso reale» nel menu Quiz:
  vedi anche le risposte giuste per missione.
- La pagina è pubblica e non nomina il cliente: la costante `CLIENTE` vale «il cliente». Per mostrare il nome basta cambiarla.
- Il progresso resta salvato nel browser, così chi ricarica la pagina non perde le risposte.

## Classifica (`classifica.html`)

Stesso login di `admin.html` (dalla dashboard c'è il pulsante «Classifica»). Tre viste: classifica finale, quiz, caso reale.

- Conta il **primo tentativo** di ogni persona per ciascuna parte; i tentativi successivi non cambiano la classifica.
- La stessa persona è riconosciuta dal nome, senza badare a maiuscole, accenti e spazi in più.
- Punteggio finale su 100 = 40% della percentuale del quiz + 60% della percentuale del caso reale.
  Chi non ha fatto una delle due parti prende 0 in quella parte. Pesi in `W_QUIZ` e `W_CASO`.
- A pari punteggio, stessa posizione. Il filtro «Dal» esclude i tentativi di prova fatti prima dell'evento.
- Si aggiorna da sola ogni 30 secondi.
