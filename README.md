# Voisin Switch
Site statique (HTML/CSS/JS) + Supabase. Les fichiers sont à la racine : rien de spécial à régler sur Vercel.

## Déploiement pas à pas
1. **Supabase** : déjà configuré (schéma appliqué, `config.js` rempli).
2. Authentication > Providers > Email : désactive « Confirm email » (plus simple pour tes voisins).
3. (Fait) Les clés sont déjà dans `config.js`.
4. **GitHub** : github.com > New repository `voisin-switch` > envoie tous les fichiers (Add file > Upload files).
5. **Vercel** : vercel.com > Add New > Project > importe le dépôt > Deploy.
6. **Compte admin** : crée ton compte sur le site, puis dans Supabase > SQL Editor :
   `update profiles set role='admin' where id=(select id from auth.users where email='TON_EMAIL');`
7. Sur le site, connecte-toi : le lien « Admin » apparaît. Ajoute tes jeux et tes créneaux chaque semaine.
