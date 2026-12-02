function fichier_xlsx = export_excel_bos(R, fichier_xlsx)
% EXPORT_EXCEL_BOS Exporte les résultats vers un fichier Excel structuré
% avec débit en sortie de buse et vitesse d'éjection des gaz à chaque instant.

% Formules Excel : true = noms de fonctions et séparateurs français (MOYENNE, SIERREUR, ';')
%                   false = noms anglais (AVERAGE, IFERROR, ',') si Excel affiche #NOM?
FORMULES_FR = true;
if FORMULES_FR
    fn_moy = 'MOYENNE'; fn_err = 'SIERREUR'; sep = ';';
else
    fn_moy = 'AVERAGE'; fn_err = 'IFERROR';  sep = ',';
end

if nargin < 2 || isempty(fichier_xlsx)
    nom_f = R.nom;
    if isfield(R, 'nom_fich'), nom_f = R.nom_fich; end
    fichier_xlsx = fullfile(R.sortie, [nom_f '_Post_Traitement_Global.xlsx']);
end
if exist(fichier_xlsx, 'file')
    delete(fichier_xlsx);
end

% Paramètres géométriques et thermodynamiques du col pour le débit buse instantané
At = pi / 4 * (R.phys.diamCol * 1e-3)^2;
cs = R.phys.cstar;
if isnan(cs) && all(isfinite([R.phys.gamma R.phys.Rgaz R.phys.Tc]))
    g = R.phys.gamma;
    Gam = sqrt(g) * (2 / (g + 1))^((g + 1) / (2 * (g - 1)));
    cs = sqrt(R.phys.Rgaz * R.phys.Tc) / Gam;
end
pa = R.phys.Patm;

% Cols soniques amont (carburant / comburant) : débits fixés en amont de la chambre
AtC = NaN; AtO = NaN;
if isfield(R.phys, 'diamColCarb') && isfinite(R.phys.diamColCarb) && R.phys.diamColCarb > 0
    AtC = pi / 4 * (R.phys.diamColCarb * 1e-3)^2;
end
if isfield(R.phys, 'diamColComb') && isfinite(R.phys.diamColComb) && R.phys.diamColComb > 0
    AtO = pi / 4 * (R.phys.diamColComb * 1e-3)^2;
end
cstarC = cs; cstarO = cs;
if isfield(R.phys, 'cstarCarb') && isfinite(R.phys.cstarCarb), cstarC = R.phys.cstarCarb; end
if isfield(R.phys, 'cstarComb') && isfinite(R.phys.cstarComb), cstarO = R.phys.cstarComb; end
lignes_absolu = true;
if isfield(R, 'lignes_absolu') && ~isempty(R.lignes_absolu) && all(isfinite(R.lignes_absolu))
    lignes_absolu = logical(R.lignes_absolu);
end
ratio_c = NaN;
if isfield(R.phys, 'gamma') && isfinite(R.phys.gamma)
    ratio_c = (2 / (R.phys.gamma + 1))^(-R.phys.gamma / (R.phys.gamma - 1));
end

% --- Feuille 1 : Valeurs Moyennes par tir ---
entetes_moy = {'Accélération Z [G]', 'Pression Carburant [bar]', 'Pression Comburant [bar]', ...
               'Pression Chambre [bar]', 'Poussée normalisée (tare amont) [g]', 'Demi-angle du jet [°]', ...
               'Débit massique injecté (cols amont) [kg/s]', 'Vitesse d''éjection des gaz [m/s]', ...
               'Origine virtuelle du jet x_0 [cm]', 'Position u = 10% u_max [cm]', ...
               'Débit col carburant [g/s]', 'Débit col comburant [g/s]', ...
               'Vitesse axiale à l''origine u_0 [m/s]', 'Débit de sortie (F/u_0) [g/s]', ...
               'Demi-largeur du déficit à l''origine [mm]'};

num_p = 1;
grav_p = R.config_g;
carb_p = 'Carburant';
comb_p = 'Comburant';
if isfield(R, 'parabole') && isfield(R.parabole, 'num') && ~isempty(R.parabole.num)
    num_p = R.parabole.num;
    grav_p = R.parabole.gravite;
    carb_p = R.parabole.carburant;
    comb_p = R.parabole.comburant;
end

writecell({sprintf('%s : Parabole %d - Essai %s - Moyenné sur %d tir(s)   %s - %s', ...
            R.nom, num_p, grav_p, height(R.bilan), carb_p, comb_p)}, ...
          fichier_xlsx, 'Sheet', 'Valeurs Moyennes par tir', 'Range', 'B6');
writecell(entetes_moy, fichier_xlsx, 'Sheet', 'Valeurs Moyennes par tir', 'Range', 'C7');

lignes_tir = {'Tir 1', 'Tir 2', 'Tir 3'};
for idx = 1:3
    row = 7 + idx; % lignes 8, 9, 10
    writecell(lignes_tir(idx), fichier_xlsx, 'Sheet', 'Valeurs Moyennes par tir', ...
              'Range', sprintf('B%d', row));
    if idx <= height(R.bilan)
        b = R.bilan(idx, :);
        mdot_buse_kgs = b.mdot_col_gps / 1000;
        if ~isfinite(mdot_buse_kgs) && isfinite(b.mdot_bos_gps)
            mdot_buse_kgs = b.mdot_bos_gps / 1000;
        end
        vals = [b.accel_Z_G, b.P_carburant_bar, b.P_comburant_bar, b.P_chambre_bar, ...
                b.poussee_g, b.demi_angle_deg, mdot_buse_kgs];
        writematrix(vals, fichier_xlsx, 'Sheet', 'Valeurs Moyennes par tir', ...
                    'Range', sprintf('C%d:I%d', row, row));
        if ismember('x_seuil_jet_cm', R.bilan.Properties.VariableNames)
            fit_vals = [b.fit_x0_cm, b.x_seuil_jet_cm];
            writematrix(fit_vals, fichier_xlsx, 'Sheet', 'Valeurs Moyennes par tir', ...
                        'Range', sprintf('K%d:L%d', row, row));
        end
        if ismember('mdot_carb_gps', R.bilan.Properties.VariableNames)
            writematrix([b.mdot_carb_gps, b.mdot_comb_gps], fichier_xlsx, ...
                        'Sheet', 'Valeurs Moyennes par tir', 'Range', sprintf('M%d:N%d', row, row));
        end
        if ismember('u_axe_origine_ms', R.bilan.Properties.VariableNames)
            writematrix([b.u_axe_origine_ms, b.mdot_sortie_gps], fichier_xlsx, ...
                        'Sheet', 'Valeurs Moyennes par tir', 'Range', sprintf('O%d:P%d', row, row));
        end
        if ismember('demi_largeur_deficit_mm', R.bilan.Properties.VariableNames)
            writematrix(b.demi_largeur_deficit_mm, fichier_xlsx, ...
                        'Sheet', 'Valeurs Moyennes par tir', 'Range', sprintf('Q%d', row));
        end
    end
    % Vitesse d'éjection des gaz [m/s] = (Poussée [kg] * g0) / Débit buse [kg/s]
    writecell({sprintf('=%s((G%d/1000)*980665/100000/I%d%s"")', fn_err, row, row, sep)}, fichier_xlsx, ...
              'Sheet', 'Valeurs Moyennes par tir', 'Range', sprintf('J%d', row));
end

writecell({'Moyenne'}, fichier_xlsx, 'Sheet', 'Valeurs Moyennes par tir', 'Range', 'B11');
cols_moy = {'C','D','E','F','G','H','I','J'};
for c_i = 1:numel(cols_moy)
    col_let = cols_moy{c_i};
    writecell({sprintf('=%s(%s(%s8:%s10)%s"")', fn_err, fn_moy, col_let, col_let, sep)}, fichier_xlsx, ...
              'Sheet', 'Valeurs Moyennes par tir', 'Range', sprintf('%s11', col_let));
end

% --- Feuille 2 : Evolution Temporelle par tir ---
entetes_temp = {'Temps [s]', 'Accélération Z [G]', 'Pression Carburant [bar]', ...
                'Pression Comburant [bar]', 'Pression Chambre [bar]', 'Poussée normalisée (tare amont) [g]', ...
                'Demi-angle du jet [°]', 'Débit de sortie (F/u_0) [kg/s]', ...
                'Vitesse d''éjection des gaz [m/s]', ...
                'Débit col carburant [g/s]', 'Débit col comburant [g/s]'};

writecell({sprintf('%s : Parabole %d - Essai %s - %s - %s', R.nom, num_p, grav_p, carb_p, comb_p)}, ...
          fichier_xlsx, 'Sheet', 'Evolution Temporelle par tir', 'Range', 'B4');
writecell(entetes_temp, fichier_xlsx, 'Sheet', 'Evolution Temporelle par tir', 'Range', 'C5');

tab = R.tableau;
d = R.donnees_csv;
n_img = height(tab);

% Détection capteur absolu vs relatif pour Pc(t)
absolu = true;
base_poussee = 0;
if ~isempty(d)
    if ismember('Valeur P. Chambre (bar)', d.Properties.VariableNames)
        base_pc = median(d.('Valeur P. Chambre (bar)')(1:min(10, height(d))), 'omitnan');
        if isnan(R.phys.capteurAbsolu)
            absolu = base_pc > 0.6;
        else
            absolu = logical(R.phys.capteurAbsolu);
        end
    end
    if ismember('Valeur Masse / Poussée (g)', d.Properties.VariableNames)
        base_poussee = median(d.('Valeur Masse / Poussée (g)')(1:min(10, height(d))), 'omitnan');
    end
end

a_poussee_norm = ismember('poussee_norm_g', tab.Properties.VariableNames);
bloc = cell(n_img, 12);   % colonnes B..M

% Débit imposé nul hors des fenêtres d'ouverture des électrovannes ;
% u_0 = vitesse axiale à l'origine du jet du tir actif (pour le débit de sortie)
has_u0 = ismember('u_axe_origine_ms', R.bilan.Properties.VariableNames);
ev_on = false(n_img, 1);
u0_frame = nan(n_img, 1);
for k = 1:n_img
    for it = 1:numel(R.tirs)
        if isfinite(R.tirs(it).t_on) && isfinite(R.tirs(it).t_off) && ...
           tab.t_s(k) >= R.tirs(it).t_on - 1e-9 && tab.t_s(k) <= R.tirs(it).t_off + 1e-9
            ev_on(k) = true;
            if has_u0
                pos_b = find(R.bilan.tir == R.tirs(it).num_tir, 1);
                if ~isempty(pos_b), u0_frame(k) = R.bilan.u_axe_origine_ms(pos_b); end
            end
            break;
        end
    end
end

% Correction de pression (nulle par défaut : pSortie = Patm)
Ae_x = pi / 4 * (R.phys.diamSortie * 1e-3)^2;
corr_t = 0;
if isfinite(R.phys.pSortie), corr_t = (R.phys.pSortie - pa) * Ae_x; end

for k = 1:n_img
    row = 5 + k;
    t_k = tab.t_s(k);
    az_k = NaN; pf_k = NaN; po_k = NaN; pc_k = NaN; pouss_k = NaN;
    if ~isempty(d)
        [~, idx_c] = min(abs(d.t - t_k));
        if ismember('Accel Z (g)', d.Properties.VariableNames), az_k = d.('Accel Z (g)')(idx_c); end
        if ismember('Valeur P. Carburant (bar)', d.Properties.VariableNames), pf_k = d.('Valeur P. Carburant (bar)')(idx_c); end
        if ismember('Valeur P. Comburant (bar)', d.Properties.VariableNames), po_k = d.('Valeur P. Comburant (bar)')(idx_c); end
        if ismember('Valeur P. Chambre (bar)', d.Properties.VariableNames), pc_k = d.('Valeur P. Chambre (bar)')(idx_c); end
        if ismember('Valeur Masse / Poussée (g)', d.Properties.VariableNames)
            pouss_k = d.('Valeur Masse / Poussée (g)')(idx_c) - base_poussee;
        end
    end
    % Poussée normalisée calculée dans calcul_bos_tir (tare = 5 mesures amont de chaque tir)
    if a_poussee_norm && isfinite(tab.poussee_norm_g(k))
        pouss_k = tab.poussee_norm_g(k);
    end

    ang_k = R.demi_angles(1);
    tir_actif = tab.tir(k);
    if tir_actif > 0
        pos = find([R.tirs.num_tir] == tir_actif, 1);
        if ~isempty(pos) && pos <= numel(R.demi_angles)
            ang_k = R.demi_angles(pos);
        end
    end

    % Débit de sortie [kg/s] : quantité de mouvement mdot = (F - corr) / u_0, imposé nul
    % hors des fenêtres d'ouverture des électrovannes ; débits cols amont en comparaison
    m_c = NaN; m_o = NaN; mdot_buse_k = NaN; mdot_sortie_k = NaN;
    if ~ev_on(k)
        m_c = 0; m_o = 0; mdot_buse_k = 0; mdot_sortie_k = 0;
    else
        if isfinite(pc_k)
            Pc_abs_t = pc_k * 1e5; if ~absolu, Pc_abs_t = Pc_abs_t + pa; end
            P_ref_t = max(Pc_abs_t, pa);
            if isfinite(pf_k) && isfinite(AtC) && (~isfinite(ratio_c) || pf_k * 1e5 > ratio_c * P_ref_t)
                Pf_abs = pf_k * 1e5; if ~lignes_absolu, Pf_abs = Pf_abs + pa; end
                m_c = Pf_abs * AtC / cstarC;
            end
            if isfinite(po_k) && isfinite(AtO) && (~isfinite(ratio_c) || po_k * 1e5 > ratio_c * P_ref_t)
                Po_abs = po_k * 1e5; if ~lignes_absolu, Po_abs = Po_abs + pa; end
                m_o = Po_abs * AtO / cstarO;
            end
            if isfinite(m_c) || isfinite(m_o)
                mdot_buse_k = sum([m_c m_o], 'omitnan');
            end
        end
        if isfinite(u0_frame(k)) && u0_frame(k) > 0 && isfinite(pouss_k)
            mdot_sortie_k = (max(pouss_k, 0) * 9.80665 / 1000 - corr_t) / u0_frame(k);
        end
    end

    vals_t = [t_k, az_k, pf_k, po_k, pc_k, pouss_k, ang_k, mdot_sortie_k];
    bloc{k, 1} = sprintf('Frame %d', tab.image(k));
    for j = 1:8
        bloc{k, 1 + j} = vals_t(j);
    end
    bloc{k, 11} = m_c * 1000;
    bloc{k, 12} = m_o * 1000;
    % Vitesse d'éjection [m/s] à l'instant k = Poussée [kg] * g0 / Débit de sortie [kg/s] (= u_0 par construction)
    bloc{k, 10} = sprintf('=%s((H%d/1000)*980665/100000/J%d%s"")', fn_err, row, row, sep);
end
writecell(bloc, fichier_xlsx, 'Sheet', 'Evolution Temporelle par tir', 'Range', 'B6');

% --- Feuille 3 : Schéma Banc, Planning Tir, Cols ---
cols_info = {
    'Les cols soniques utilisés sont : ';
    'Carburant 2 : 652_A';
    'Carburant 1 : 652_B';
    'Comburant 1 : 652_C';
    'Comburant 4 : 639_D';
    'Comburant 3 : 649_B';
    'Comburant 2 : PAS DE COL';
    'Col d''éjection : 1,9 mm';
    sprintf('Col carburant (amont) : %.2f mm', R.phys.diamColCarb);
    sprintf('Col comburant (amont) : %.2f mm', R.phys.diamColComb)
};
writecell(cols_info, fichier_xlsx, 'Sheet', 'Schéma Banc, Planning Tir, Cols', 'Range', 'L4');
fps_est = 10;
if numel(tab.t_s) >= 2 && (tab.t_s(2) - tab.t_s(1)) > 0
    fps_est = round(1 / (tab.t_s(2) - tab.t_s(1)));
end
writecell({sprintf('Les images BOS ont été capturées à raison de %g images par seconde.', fps_est)}, ...
          fichier_xlsx, 'Sheet', 'Schéma Banc, Planning Tir, Cols', 'Range', 'L13');

fprintf('Export Excel terminé : %s\n', fichier_xlsx);
end