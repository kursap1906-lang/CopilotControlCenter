UPDATE "Bot"
SET "name" = CASE
  WHEN "name" = 'BuildApp · Lider OpenAI' THEN 'BuildApp · Lider Zespołu'
  ELSE 'Lider Zespołu'
END,
"updatedAt" = CURRENT_TIMESTAMP
WHERE "automation"->>'kind' = 'OPENAI_TEAM_LEADER'
  AND "name" IN ('Lider OpenAI', 'Lider Open AI', 'BuildApp · Lider OpenAI');
