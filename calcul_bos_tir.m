function R = calcul_bos_tir(dossier, varargin)
% CALCUL_BOS_TIR Moteur de dépouillement BOS pour 1 tir ou plusieurs tirs.
%
% Options supplémentaires :
%   'nom_essai'  : nom de l'essai/tir (ex : 'Parabole 3 (2g/Face à Face)') utilisé dans
%                  les titres de toutes les figures et graphiques produites.
%   'seuil_jet'  : fraction de u_max pour le fit u(x) = A/(x - x0) (défaut 0.10).
%
% La poussée est normalisée par une tare amont : moyenne de toutes les mesures de
% poussée entre la fin du tir précédent et l'ouverture des électrovannes du tir
% courant (pas de tare réalisée au sol et dérive due au vol), la poussée du tir
% valant |poussée(t) - tare amont|.
%
% Le débit massique total est fixé par les cols soniques AMONT (avant la chambre),
% alimentés par les pressions des lignes carburant/comburant :
%   Débit isentropique sonique par col amont (gaz parfait, col supposé sonique) :
%   mdot_col = P0_abs * At * sqrt(gamma/(R*T0)) * (2/(gamma+1))^((gamma+1)/(2*(gamma-1)))
%   soit mdot = P0_abs * At / c*. Un seul col par ligne : 'diamColCarb' et
%   'diamColComb' (mm), c* spécifiques 'cstarCarb'/'cstarComb' (hélium par défaut).
%   Le débit d'éjection total est la somme des deux cols amont. Ces deux diamètres
%   sont OBLIGATOIRES : tout repli sur le col d'éjection (Pc * At / c*) est supprimé.
%
%   Débit de sortie (quantité de mouvement) : mdot_sortie = (F - correction_pression)
%   / u_axe(x = 0), avec u_axe(0) la vitesse axiale moyenne à l'origine du jet (champ
%   BOS moyen du tir). Il est nul hors des fenêtres d'ouverture des électrovannes.
%
%   Echelle du champ de vitesse reconstruit : la forme u(r) est le profil de déficit
%   de densité (proxy de la concentration en gaz éjecté, max à l'axe), et la
%   normalisation par la poussée (int(rho u² dA) = F) utilise une densité de MELANGE
%   PHYSIQUE rho = rho_air - c*(rho_air - rho_gaz), avec rho_gaz = Patm/(R*T0) et c la
%   concentration normalisée par le déficit maximal du champ (dilution en aval
%   respectée). L'échelle ne dépend ainsi plus de l'amplitude calibrée BOS (Gf, ZD,
%   K), mais uniquement de la largeur mesurée du jet : une erreur de calibration
%   d'amplitude ne biaise plus u, mdot_sortie = F/u_0 ni Isp.
%
%   La forme de vitesse est en outre contrainte au COEUR du jet : Gaussienne de
%   demi-largeur R_deficit/1.2, où R_deficit est le rayon à 50 % du déficit mesuré
%   (R_deficit/1.2 car le profil de vitesse est un peu plus étroit que le profil de
%   concentration, Sc_t ~ 0.7). Un halo large mais faible (bruit, fond enrichi en
%   hélium autour du jet) dominerait sinon l'intégrale de quantité de mouvement et
%   écraserait l'échelle des vitesses. R_deficit à l'origine est affiché en console
%   et exporté dans l'Excel : il doit être de l'ordre du rayon de la buse (~2.5 mm).

p = inputParser;
p.StructExpand = false;
addRequired(p, 'dossier', @(s) ischar(s) || isstring(s));
addParameter(p, 'csv', '');
addParameter(p, 'tirs_cibles', []);
addParameter(p, 'config_g', '');
addParameter(p, 'parabole_info', struct());
addParameter(p, 'moy', []);
addParameter(p, 'marge', [0.3 0.1]);
addParameter(p, 'ref', []);
addParameter(p, 'fps', 10);
addParameter(p, 'decalage', 0);
addParameter(p, 'xEntree', 150);
addParameter(p, 'xAval', 1300);
addParameter(p, 'xProfils', []);
addParameter(p, 'plageAngle', []);
addParameter(p, 'phys', struct());
addParameter(p, 'nom_essai', '');
addParameter(p, 'seuil_jet', 0.10);
addParameter(p, 'sortie', '');
addParameter(p, 'delim', ',');
addParameter(p, 'afficher', true);
addParameter(p, 'video', false);
parse(p, dossier, varargin{:});
o = p.Results;

PHYS = struct('echelle_1', 12, 'echelle_2', 21.1, 'echelle', NaN, ...
              'ZD', 180, 'K', 1.96e-4, 'Tamb', 293.15, 'Patm', 0.8311e5, ...
              'diamCol', 1.9, 'diamSortie', 5, 'cstar', NaN, 'gamma', 1.67, 'Rgaz', 2077.3, 'Tc', 293.15, ...
              'pSortie', 0.8311e5, 'capteurAbsolu', NaN, ...
              'diamColCarb', NaN, 'diamColComb', NaN, 'cstarCarb', NaN, 'cstarComb', NaN, ...
              'capteurLignesAbsolu', NaN, ...
              'CdA_carb', NaN, 'CdA_comb', NaN, 'rho_carb', 2.562, 'rho_comb', 2.562);
cp_u = fieldnames(o.phys);
for i = 1:numel(cp_u)
    if isfield(PHYS, cp_u{i}), PHYS.(cp_u{i}) = o.phys.(cp_u{i}); end
end
if isfield(o.phys, 'echelle') && isfinite(o.phys.echelle) && ~isfield(o.phys, 'echelle_1')
    PHYS.echelle_1 = o.phys.echelle;
end

% Deux cols soniques amont obligatoires (un carburant, un comburant) :
% le repli sur le col d'éjection (Pc * At / c*) a été supprimé.
if ~(isscalar(PHYS.diamColCarb) && isfinite(PHYS.diamColCarb) && PHYS.diamColCarb > 0) || ...
   ~(isscalar(PHYS.diamColComb) && isfinite(PHYS.diamColComb) && PHYS.diamColComb > 0)
    error('calcul_bos_tir:colsAmontManquants', ...
          ['Diamètres des cols soniques amont manquants ou invalides : renseignez le col ' ...
           'carburant ET le col comburant en mm (champs 6 de l''IHM, ex : 1.2). ' ...
           'Le repli sur le col d''éjection (Pc * At / c*) n''est plus disponible.']);
end

LISSAGE   = 6;
BORD      = 40;
SOUS      = 4;
SEUIL_PC  = 2.0;
GAP_TIR   = 0.3;
DUREE_MIN = 0.2;
RAB_AVANT = 3;
RAB_APRES = 3;
G0        = 9.80665;
SIGNE_BOS = -1;
COL_PF = 'Valeur P. Carburant (bar)';
COL_PO = 'Valeur P. Comburant (bar)';
COL_PC = 'Valeur P. Chambre (bar)';
COL_M  = 'Valeur Masse / Poussée (g)';
COL_EV = 'État EV1 - Fuel';

dossier = char(o.dossier);
[~, nom] = fileparts(regexprep(dossier, '[\\/]+$', ''));
nom = strrep(nom, '_frames', '');
sortie = char(o.sortie);
if isempty(sortie), sortie = [regexprep(dossier, '[\\/]+$', '') '_BOS']; end
if ~exist(sortie, 'dir'), mkdir(sortie); end
vis = 'off'; if o.afficher, vis = 'on'; end

label_para = 'Parabole non identifiée';
if isfield(o.parabole_info, 'num') && ~isempty(o.parabole_info.num)
    label_para = sprintf('Parabole %d (%s | %s + %s)', ...
        o.parabole_info.num, o.parabole_info.gravite, ...
        o.parabole_info.carburant, o.parabole_info.comburant);
elseif ~isempty(o.config_g)
    label_para = sprintf('Condition %s', o.config_g);
end

nom_essai = strtrim(char(o.nom_essai));
if ~isempty(nom_essai), nom = nom_essai; end
nom_fich = regexprep(nom, '[\\/:*?"<>|]+', '_');

fprintf('=== Dépouillement BOS : %s [%s]\n    résultats -> %s\n', nom, label_para, sortie);

fich_all = [dir(fullfile(dossier, '*.tif')); dir(fullfile(dossier, '*.tiff')); ...
            dir(fullfile(dossier, '*.bmp')); dir(fullfile(dossier, '*.png'))];
if isempty(fich_all), error('Aucune image dans %s', dossier); end
[~, ordre] = sort({fich_all.name});
fich_all = fullfile(dossier, {fich_all(ordre).name});
N_total = numel(fich_all);
brut = imread(fich_all{1});
[H, W] = size(brut, 1, 2);
t_img_all = (0:N_total-1)' / o.fps + o.decalage;
frames_orig_all = (0:N_total-1)';

d = []; interv_all = zeros(0, 2);
if ~isempty(o.csv) && exist(char(o.csv), 'file')
    d = lire_csv(char(o.csv));
    if ismember(COL_EV, d.Properties.VariableNames)
        ouvert = startsWith(lower(string(d.(COL_EV))), "ouv");
        interv_all = intervalles_ouverts(d.t, ouvert, GAP_TIR, DUREE_MIN);
    end
end

if isempty(o.tirs_cibles)
    if ~isempty(interv_all), tirs_idx = 1:size(interv_all, 1); else, tirs_idx = 1; end
else
    tirs_idx = unique(o.tirs_cibles(:))';
end

% Détermination des bornes de début et de fin (en frames d'origine 0-based)
nT = numel(tirs_idx);
bornes_tirs = zeros(nT, 2);
t_on_list = nan(nT, 1);
t_off_list = nan(nT, 1);

for idx_c = 1:nT
    num_t = tirs_idx(idx_c);
    if ~isempty(o.moy) && size(o.moy, 1) >= idx_c
        w_orig = [max(0, o.moy(idx_c, 1)), min(N_total - 1, o.moy(idx_c, 2))];
        bornes_tirs(idx_c, :) = w_orig;
        if num_t <= size(interv_all, 1)
            t_on_list(idx_c) = interv_all(num_t, 1);
            t_off_list(idx_c) = interv_all(num_t, 2);
        end
    elseif ~isempty(interv_all) && num_t <= size(interv_all, 1)
        t0_v = interv_all(num_t, 1);
        t1_v = interv_all(num_t, 2);
        t_on_list(idx_c) = t0_v;
        t_off_list(idx_c) = t1_v;
        k_on_f  = find(t_img_all >= t0_v, 1) - 1;
        k_off_f = find(t_img_all <= t1_v, 1, 'last') - 1;
        if isempty(k_on_f), k_on_f = 0; end
        if isempty(k_off_f), k_off_f = N_total - 1; end
        bornes_tirs(idx_c, :) = [max(0, k_on_f), min(N_total - 1, k_off_f)];
    else
        k_s = min(N_total - 1, max(0, (num_t - 1) * 35));
        k_e = min(N_total - 1, k_s + 15);
        bornes_tirs(idx_c, :) = [k_s, k_e];
    end
end

k_min_orig = max(0, min(bornes_tirs(:, 1)) - RAB_AVANT);
k_max_orig = min(N_total - 1, max(bornes_tirs(:, 2)) + RAB_APRES);
if k_max_orig < k_min_orig
    k_min_orig = 0;
    k_max_orig = N_total - 1;
end

% Image de référence avant découpage
t_on_ref = NaN;
if ~isempty(interv_all), t_on_ref = interv_all(1, 1); end

if ~isempty(o.ref)
    ref_orig = o.ref(1):min(N_total - 1, o.ref(2));
    origine_ref = 'imposées par l''utilisateur';
elseif isfinite(t_on_ref)
    idx_avant = find(t_img_all < t_on_ref - 0.05) - 1;
    if numel(idx_avant) >= 2
        ref_orig = idx_avant(:)';
        origine_ref = 'd''après l''ouverture des électrovannes (CSV)';
    else
        ref_orig = 0:min(N_total - 1, max(1, k_min_orig - 1));
        if numel(ref_orig) < 2, ref_orig = 0:min(N_total - 1, 2); end
        origine_ref = 'images initiales de la séquence';
    end
else
    ref_orig = 0:min(N_total - 1, max(1, k_min_orig - 1));
    if numel(ref_orig) < 2, ref_orig = 0:min(N_total - 1, 2); end
    origine_ref = 'images initiales de la séquence';
end
ref_orig = unique(max(0, min(N_total - 1, round(ref_orig(:)))));
fprintf('    références : frames %d à %d (%s)\n', ref_orig(1), ref_orig(end), origine_ref);

reference = zeros(H, W, 'single');
for idx_r = 1:numel(ref_orig)
    f_num = ref_orig(idx_r);
    reference = reference + lire_image(fich_all{f_num + 1});
end
reference = reference / numel(ref_orig);

flou = imgaussfilt(reference, 15);
masque = flou > 0.7 * pct(flou(:), 90);
masque([1:BORD, end-BORD+1:end], :) = false;
masque(:, [1:BORD, end-BORD+1:end]) = false;
[XX, YY] = meshgrid(single(1:W), single(1:H));

idx_retenus = (k_min_orig + 1):(k_max_orig + 1);
fich = fich_all(idx_retenus);
N = numel(fich);
t_img = t_img_all(idx_retenus);
frames_orig = frames_orig_all(idx_retenus);
fprintf('    %d images traitées (frames %d à %d sur %d disponibles) %dx%d\n', ...
        N, frames_orig(1), frames_orig(end), N_total, W, H);

tirs = repmat(struct('num_tir', 0, 't_on', NaN, 't_off', NaN, 'moy_orig', [0 0], ...
                     'axe', round(H/2), 'ecart', 0), 1, nT);
sh = zeros(N, 1);

for idx_c = 1:nT
    num_t = tirs_idx(idx_c);
    tirs(idx_c).num_tir = num_t;
    tirs(idx_c).t_on = t_on_list(idx_c);
    tirs(idx_c).t_off = t_off_list(idx_c);

    if ~isempty(o.moy) && size(o.moy, 1) >= idx_c
        w_orig = [max(k_min_orig, o.moy(idx_c, 1)), min(k_max_orig, o.moy(idx_c, 2))];
    elseif ~isempty(interv_all) && num_t <= size(interv_all, 1)
        w_loc = fenetre_plateau(d, interv_all(num_t, :), t_img, o.marge, COL_PC, N);
        w_orig = [frames_orig(w_loc(1)+1), frames_orig(w_loc(2)+1)];
    else
        w_orig = [max(k_min_orig, bornes_tirs(idx_c, 1)), min(k_max_orig, bornes_tirs(idx_c, 2))];
    end
    tirs(idx_c).moy_orig = w_orig;

    mask_fen = (frames_orig >= w_orig(1)) & (frames_orig <= w_orig(2));
    sh(mask_fen) = num_t;
    fprintf('    Tir %d : fenêtre de moyenne frames %d à %d\n', num_t, w_orig(1), w_orig(2));
end

% Tare de poussée par tir : moyenne de toutes les mesures entre la fin du tir
% précédent et l'ouverture des électrovannes du tir courant (pour le tir 1 :
% toutes les mesures avant son ouverture). Pas de tare au sol, la poussée dérive
% durant le vol ; en secours, les 5 dernières mesures amont sont utilisées.
tares_g = nan(nT, 1);
if ~isempty(d) && ismember(COL_M, d.Properties.VariableNames)
    tares_g(:) = mean(d.(COL_M)(1:min(5, height(d))), 'omitnan');
    for idx_c = 1:nT
        num_t = tirs_idx(idx_c);
        if isfinite(t_on_list(idx_c))
            if num_t > 1 && num_t - 1 <= size(interv_all, 1)
                t_ref_deb = interv_all(num_t - 1, 2);
            else
                t_ref_deb = -inf;
            end
            iav = find(d.t >= t_ref_deb & d.t < t_on_list(idx_c) - 1e-6);
            if isempty(iav)
                iav = find(d.t < t_on_list(idx_c) - 1e-6);
                iav = iav(max(1, numel(iav) - 4):numel(iav));
            end
            if ~isempty(iav)
                tares_g(idx_c) = mean(d.(COL_M)(iav), 'omitnan');
            end
        end
    end
end
for idx_c = 1:nT
    tirs(idx_c).tare_poussee_g = tares_g(idx_c);
end

of = opticalFlowFarneback('NumPyramidLevels', 5, 'PyramidScale', 0.5, 'NumIterations', 5, ...
                          'NeighborhoodSize', 5, 'FilterSize', 31);
refN = reference / 255;

acc  = zeros(H, W, 2, nT);
acc2 = zeros(H, W, 2, nT);
champs = repmat(struct('dx_moy', [], 'dy_moy', [], 'dx_rms', [], 'dy_rms', [], ...
                       'rho_moy', [], 'u_moy', [], 'v_moy', []), 1, nT);

hs = floor(H / SOUS); ws = floor(W / SOUS);
petits = zeros(hs, ws, 2, N, 'single');
mp = masque(1:SOUS:SOUS*hs, 1:SOUS:SOUS*ws);   % masque à la résolution des champs sous-échantillonnés
tab = table('Size', [N 8], 'VariableTypes', repmat({'double'}, 1, 8), 'VariableNames', ...
    {'image', 't_s', 'mvt_ensemble_dx_px', 'mvt_ensemble_dy_px', 'dep_p50_px', 'dep_p99_px', 'activite_px', 'amplitude_entree_px'});
tab.amplitude_aval_px = zeros(N, 1);
yA = 301:max(302, H-348); xA = 61:min(2200, W-60);

for k = 0:N-1
    f_num = frames_orig(k+1);
    tir_courant = sh(k+1);
    if tir_courant > 0
        txt_tir = sprintf('Tir %d', tir_courant);
    else
        txt_tir = sprintf('Marge tir %s', strjoin(string(tirs_idx), ','));
    end
    fprintf('    [%s | %s] Traitement frame %d (%d / %d de la plage [%d..%d], t = %.2f s)\n', ...
            label_para, txt_tir, f_num, k+1, N, k_min_orig, k_max_orig, t_img(k+1));

    [us, vs, dx0, dy0] = champ_depl(fich{k+1}, of, refN, masque, XX, YY, LISSAGE);
    petits(:, :, 1, k+1) = us(1:SOUS:SOUS*hs, 1:SOUS:SOUS*ws);
    petits(:, :, 2, k+1) = vs(1:SOUS:SOUS*hs, 1:SOUS:SOUS*ws);
    mag = hypot(us, vs); m = mag(masque);
    zoneA = mag(yA, xA);
    tab{k+1, 1:7} = [f_num, t_img(k+1), dx0, dy0, median(m), pct(m, 99), mean(zoneA(:), 'omitnan')];

    for idx_c = 1:nT
        if f_num >= tirs(idx_c).moy_orig(1) && f_num <= tirs(idx_c).moy_orig(2)
            [a1, a2] = ajouter(acc(:,:,:,idx_c), acc2(:,:,:,idx_c), us, vs);
            acc(:,:,:,idx_c) = a1;
            acc2(:,:,:,idx_c) = a2;
        end
    end
end

for idx_c = 1:nT
    n_fen = max(1, tirs(idx_c).moy_orig(2) - tirs(idx_c).moy_orig(1) + 1);
    champs(idx_c) = finaliser(acc(:,:,:,idx_c), acc2(:,:,:,idx_c), n_fen, masque);
    [tirs(idx_c).axe, tirs(idx_c).ecart] = detecter_axe(champs(idx_c).dy_moy, o.xEntree, floor(H/5), floor(4*H/5));
end
clear acc acc2

axe_glob = tirs(1).axe;
for k = 1:N
    dyk = petits(:, :, 2, k);
    tab.amplitude_entree_px(k) = amplitude(dyk, o.xEntree, axe_glob, [50 250], [50 200], SOUS);
    tab.amplitude_aval_px(k)   = amplitude(dyk, o.xAval,   axe_glob, [50 350], [50 300], SOUS);
end
if ~isempty(d)
    tab.P_chambre_bar   = arrayfun(@(t) valeur_a(d, COL_PC, t), t_img);
    tab.P_carburant_bar = arrayfun(@(t) valeur_a(d, COL_PF, t), t_img);
    tab.P_comburant_bar = arrayfun(@(t) valeur_a(d, COL_PO, t), t_img);
end
tab.tir = sh;

% Poussée normalisée : différence absolue avec la tare amont de chaque tir
% (moyenne entre le tir précédent et le début du tir), au pas de temps des
% images et du CSV.
tare_de_t = @(tt) tare_locale(tt, t_on_list, tares_g);
poussee_ok = ~isempty(d) && ismember(COL_M, d.Properties.VariableNames) && any(isfinite(tares_g));
tab.poussee_norm_g = NaN(N, 1);
poussee_csv_t = []; poussee_csv_g = [];
if poussee_ok
    brutes_img = arrayfun(@(t) valeur_a(d, COL_M, t), t_img);
    tab.poussee_norm_g = abs(brutes_img - arrayfun(tare_de_t, t_img));
    poussee_csv_t = d.t;
    poussee_csv_g = abs(d.(COL_M) - arrayfun(tare_de_t, d.t));
end

amp = abs(tab.amplitude_entree_px);   % |amplitude BOS| en entrée, utilisée pour la vidéo
% Remarque : pas d'export de indicateurs_par_image.csv (remplacé par profils_tirX.fig)

% 4 stations transversales espacées d'un quart du champ utile : les fenêtres de
% ±25 px restent dans la zone exploitable du masque (les stations trop proches du
% bord ne donnaient aucun profil traçable, d'où une légende surchargée)
x_min_q = BORD + 26;
x_max_q = W - BORD - 25;
if x_max_q > x_min_q
    xs_quart = round(x_min_q + [0.25, 0.50, 0.75, 1.0] * (x_max_q - x_min_q));
else
    xs_quart = round([0.25, 0.50, 0.75, 1.0] * W);
    xs_quart = max(26, min(W - 25, xs_quart));
end
nx_q = numel(xs_quart);

plage = o.plageAngle; if isempty(plage), plage = [o.xEntree o.xAval]; end
z = floor(H/5):floor(4*H/5);
y = (1:H)';
rho_inf = PHYS.Patm / (287.05 * PHYS.Tamb);
calib = isfinite(PHYS.echelle_1) && isfinite(PHYS.echelle_2) && isfinite(PHYS.ZD) && isfinite(PHYS.K);
if calib
    Gf = SIGNE_BOS / (PHYS.echelle_1 * PHYS.ZD * PHYS.K);
    echelle_cm = 10 * PHYS.echelle_2;
else
    Gf = NaN;
    echelle_cm = 1;
end

if ~isempty(d)
    if isfinite(t_on_ref), av0 = d(d.t < t_on_ref - 0.05, :); else, av0 = d(1:min(10, height(d)), :); end
    if height(av0) < 1, av0 = d(1:min(10, height(d)), :); end
end

% Capteurs de ligne (carburant / comburant) absolus ou relatifs
lignes_absolu = true;
if ~isempty(d)
    if isfinite(PHYS.capteurLignesAbsolu)
        lignes_absolu = logical(PHYS.capteurLignesAbsolu);
    elseif isfinite(PHYS.capteurAbsolu)
        lignes_absolu = logical(PHYS.capteurAbsolu);
    else
        base_l = [];
        if ismember(COL_PF, av0.Properties.VariableNames), base_l(end+1) = median(av0.(COL_PF), 'omitnan'); end
        if ismember(COL_PO, av0.Properties.VariableNames), base_l(end+1) = median(av0.(COL_PO), 'omitnan'); end
        if any(isfinite(base_l)), lignes_absolu = median(base_l, 'omitnan') > 0.6; end
    end
end

L = {sprintf('Dépouillement BOS – %s (%s)', nom, label_para), ...
     sprintf('Frames traitées : %d à %d (%d images)', frames_orig(1), frames_orig(end), N), ...
     sprintf('Référence : frames %d à %d (%s)', ref_orig(1), ref_orig(end), origine_ref), ...
     sprintf('Tirs traités : %s', strjoin(arrayfun(@(x) sprintf('Tir %d', x), tirs_idx, 'UniformOutput', false), ', '))};

B_list = repmat(struct('tir', 0, 't_ouverture_s', NaN, 't_fermeture_s', NaN, ...
    'image_debut', 0, 'image_fin', 0, 'axe_px', 0, ...
    'amplitude_entree_px', NaN, 'amplitude_aval_px', NaN, 'rms99_px', NaN, ...
    'demi_angle_deg', NaN, 'incert_demi_angle_deg', NaN, 'angle_total_deg', NaN, ...
    'inclinaison_axe_deg', NaN, 'n_stations_angle', 0, ...
    'accel_Z_G', NaN, 'P_carburant_bar', NaN, 'P_comburant_bar', NaN, 'P_chambre_bar', NaN, ...
    'tare_poussee_g', NaN, 'poussee_g', NaN, 'poussee_N', NaN, ...
    'fit_x0_cm', NaN, 'fit_A_ms_cm', NaN, 'fit_umax_ms', NaN, ...
    'x_seuil_jet_cm', NaN, ...
    'rho_axe_kgm3', NaN, 'rho_sortie_kgm3', NaN, ...
    'mdot_col_gps', NaN, 'mdot_bos_gps', NaN, 'mdot_carb_gps', NaN, 'mdot_comb_gps', NaN, ...
    'c_equivalente_ms', NaN, 'Isp_s', NaN, 'u_poussee_ms', NaN, 'u_bos_masse_ms', NaN, 'u_bos_qdm_ms', NaN, ...
    'u_axe_origine_ms', NaN, 'mdot_sortie_gps', NaN, 'demi_largeur_deficit_mm', NaN), 1, nT);

Prho_cell = cell(1, nT);
Pu_cell   = cell(1, nT);
Pv_cell   = cell(1, nT);
Fjet_cell = cell(1, nT);
angles_all = nan(1, nT);

for idx_c = 1:nT
    c = champs(idx_c);
    tr = tirs(idx_c);
    sel = find((frames_orig >= tr.moy_orig(1)) & (frames_orig <= tr.moy_orig(2)));
    n_sel = numel(sel);

    a_in  = tab.amplitude_entree_px(sel);
    a_out = tab.amplitude_aval_px(sel);
    rms99 = pct(reshape(hypot(c.dx_rms, c.dy_rms), [], 1), 99);
    A = angle_jet(c.dy_moy, plage, H);
    angles_all(idx_c) = A.demi;

    bl = struct('F', NaN, 'pousse_g', NaN, 'pc', NaN, 'pf', NaN, 'po', NaN, 'pc_av', NaN, 'az', NaN);
    if ~isempty(d) && ~isempty(sel)
        t0 = t_img(sel(1)) - 0.05;
        t1 = t_img(sel(end)) + 0.05;
        pl = d(d.t >= t0 & d.t <= t1, :);
        if height(pl) >= 1
            if isfinite(tares_g(idx_c))
                pousse = mean(pl.(COL_M), 'omitnan') - tares_g(idx_c);
            else
                pousse = median(pl.(COL_M)) - median(av0.(COL_M));
            end
            pousse = abs(pousse);
            bl.pousse_g = pousse;
            bl.F = pousse / 1000 * G0;
            bl.pc = mean(pl.(COL_PC), 'omitnan');
            bl.pf = mean(pl.(COL_PF), 'omitnan');
            bl.po = mean(pl.(COL_PO), 'omitnan');
            bl.pc_av = median(av0.(COL_PC), 'omitnan');
            if ismember('Accel Z (g)', pl.Properties.VariableNames)
                bl.az = mean(pl.('Accel Z (g)'), 'omitnan');
            end
        end
    end

    Q = bilan_physique(PHYS, bl.F, bl.pc, bl.pf, bl.po, bl.pc_av, NaN, G0, lignes_absolu);
    rho_moy = nan(H, W, 'single');
    u_moy   = nan(H, W, 'single');
    v_moy   = nan(H, W, 'single');
    rho_e = NaN; rho_axe = NaN;
    info_champ = struct('R_half_mm', NaN);
    if calib
        [rho_moy, u_moy, v_moy, info_champ] = reconstruire_champs_2D(c.dy_moy, tr.axe, Gf, rho_inf, PHYS, bl.F, Q.mdot_col);
        pr_e = mean(c.dy_moy(:, max(1, o.xEntree-25):min(W, o.xEntree+24)), 2, 'omitnan');
        [yh, yb, ~, ok] = lobes_station(pr_e, z);
        if ok, yc = (yh + yb) / 2; else, yc = tr.axe; end
        [r, dr] = densite_radiale_col(pr_e, yc, Gf);
        if ~isempty(r)
            rho_axe = rho_inf + dr(1);
            if isfinite(PHYS.diamSortie)
                rho_e = rho_section(r, dr, 0.5 * PHYS.diamSortie * PHYS.echelle_2, rho_inf);
            end
        end
        Q = bilan_physique(PHYS, bl.F, bl.pc, bl.pf, bl.po, bl.pc_av, rho_e, G0, lignes_absolu);
    end
    champs(idx_c).rho_moy = rho_moy;
    champs(idx_c).u_moy   = u_moy;
    champs(idx_c).v_moy   = v_moy;

    % Vitesse axiale moyenne dans l'axe du panache + fit u(x) = A/(x - x0)
    y_bande_axe = max(1, tr.axe - 5):min(H, tr.axe + 5);
    u_axe_x = mean(u_moy(y_bande_axe, :), 1, 'omitnan');
    Fjet = fit_jet_u((1:W) / echelle_cm, u_axe_x, o.seuil_jet);
    Fjet_cell{idx_c} = Fjet;

    % Débit de sortie par quantité de mouvement : mdot = (F - corr) / u_axe(x = 0)
    i0 = find(isfinite(u_axe_x), 1, 'first');
    u_axe0 = NaN;
    if ~isempty(i0)
        u_axe0 = mean(u_axe_x(i0:min(numel(u_axe_x), i0 + 4)), 'omitnan');
    end
    Ae_loc = pi / 4 * (PHYS.diamSortie * 1e-3)^2;
    corr_loc = 0;
    if isfinite(PHYS.pSortie), corr_loc = (PHYS.pSortie - PHYS.Patm) * Ae_loc; end
    mdot_sortie = NaN;
    if isfinite(u_axe0) && u_axe0 > 0 && isfinite(bl.F)
        mdot_sortie = (bl.F - corr_loc) / u_axe0;
    end

    % Remplissage du bilan de ce tir (lu ensuite par export_excel_bos)
    Bt = B_list(idx_c);
    Bt.tir = tr.num_tir; Bt.t_ouverture_s = tr.t_on; Bt.t_fermeture_s = tr.t_off;
    Bt.image_debut = tr.moy_orig(1); Bt.image_fin = tr.moy_orig(2); Bt.axe_px = tr.axe;
    Bt.amplitude_entree_px = mean(a_in, 'omitnan'); Bt.amplitude_aval_px = mean(a_out, 'omitnan');
    Bt.rms99_px = rms99;
    Bt.demi_angle_deg = A.demi; Bt.incert_demi_angle_deg = A.incert; Bt.angle_total_deg = A.total;
    Bt.inclinaison_axe_deg = A.incl; Bt.n_stations_angle = A.n;
    Bt.accel_Z_G = bl.az; Bt.P_carburant_bar = bl.pf; Bt.P_comburant_bar = bl.po; Bt.P_chambre_bar = bl.pc;
    Bt.tare_poussee_g = tares_g(idx_c);
    Bt.poussee_g = bl.pousse_g; Bt.poussee_N = bl.F;
    Bt.fit_x0_cm = Fjet.x0; Bt.fit_A_ms_cm = Fjet.A; Bt.fit_umax_ms = Fjet.umax;
    Bt.x_seuil_jet_cm = Fjet.x_seuil;
    Bt.rho_axe_kgm3 = rho_axe; Bt.rho_sortie_kgm3 = rho_e;
    Bt.mdot_col_gps = Q.mdot_col * 1000; Bt.mdot_bos_gps = Q.mdot_bos * 1000;
    Bt.mdot_carb_gps = Q.mdot_carb * 1000; Bt.mdot_comb_gps = Q.mdot_comb * 1000;
    Bt.u_axe_origine_ms = u_axe0; Bt.mdot_sortie_gps = mdot_sortie * 1000;
    Bt.demi_largeur_deficit_mm = info_champ.R_half_mm;
    Bt.c_equivalente_ms = Q.c_eq; Bt.Isp_s = Q.Isp; Bt.u_poussee_ms = Q.u_poussee;
    Bt.u_bos_masse_ms = Q.u_bos_masse; Bt.u_bos_qdm_ms = Q.u_bos_qdm;
    B_list(idx_c) = Bt;

    % Extraction des 4 profils transversaux espacés de W/4
    Prho = nan(H, nx_q);
    Pu   = nan(H, nx_q);
    Pv   = nan(H, nx_q);
    for i = 1:nx_q
        xq = xs_quart(i);
        Prho(:, i) = mean(rho_moy(:, xq-25:xq+24), 2, 'omitnan');
        Pu(:, i)   = mean(u_moy(:, xq-25:xq+24),   2, 'omitnan');
        Pv(:, i)   = mean(v_moy(:, xq-25:xq+24),   2, 'omitnan');
    end
    Prho_cell{idx_c} = Prho;
    Pu_cell{idx_c}   = Pu;
    Pv_cell{idx_c}   = Pv;

% --- Génération et sauvegarde de la figure MATLAB profils_tirX.fig ---
    fig_prof = figure('Visible', vis, 'Position', [80 80 1500 920], 'Color', 'w');
    x_cm = (1:W) / echelle_cm;
    % Origine y = 0 sur l'axe moyen du panache : haut < 0, bas > 0
    y_rel_cm = ((1:H)' - tr.axe) / echelle_cm;
    ylim_rel_cm = [-650, 650] / echelle_cm;
    ylim_rel_cm = [max(y_rel_cm(1), ylim_rel_cm(1)), min(y_rel_cm(end), ylim_rel_cm(2))];

    % Graphique 1 : Vitesse moyenne dans l'axe du panache u(x, y_axe) + fit u(x) = A/(x - x0)
    subplot(2, 2, 1); hold on; grid on;
    plot(x_cm, u_axe_x, 'Color', [0.12 0.37 0.68], 'LineWidth', 1.8);
    txt_fit = '';
    if Fjet.ok
        plot(Fjet.x_fit, Fjet.u_fit, 'r--', 'LineWidth', 1.4);
        xline(Fjet.x0, 'r:', sprintf('x_0 virtuel = %.1f cm', Fjet.x0), 'LineWidth', 1.2, 'LabelOrientation', 'aligned');
        xline(Fjet.x_seuil, 'k--', ...
              sprintf('u = %.0f%% u_{max} : x = %.1f cm', 100 * o.seuil_jet, Fjet.x_seuil), ...
              'LineWidth', 1.0, 'LabelOrientation', 'aligned');
        txt_fit = sprintf(' | fit A/(x - x_0) : A = %.1f m.s^{-1}.cm, x_0 = %.1f cm', Fjet.A, Fjet.x0);
    end
    xlabel('Position axiale x (cm)');
    ylabel('Vitesse axiale u (m/s)');
    title(sprintf('Vitesse moyenne dans l''axe du panache (y_{axe} = %.2f cm)%s', tr.axe / echelle_cm, txt_fit));

    couleurs_q = lines(nx_q);
    labels_q = arrayfun(@(i) sprintf('x = %d/4 champ (%.2f cm)', i, xs_quart(i)/echelle_cm), ...
                        1:nx_q, 'UniformOutput', false);

    % Graphique 2 : 4 profils transversaux de masse volumique rho(y_rel)
    subplot(2, 2, 2); hold on; grid on;
    for i = 1:nx_q
        if ~any(isfinite(Prho(:, i))), continue; end
        plot(Prho(:, i), y_rel_cm, 'Color', couleurs_q(i, :), 'LineWidth', 1.5, 'DisplayName', labels_q{i});
    end
    yline(0, 'k:', 'HandleVisibility', 'off');
    xline(rho_inf, 'k--', 'DisplayName', '\rho ambiant');
    set(gca, 'YDir', 'reverse'); ylim(ylim_rel_cm);
    xlabel('Masse volumique \rho (kg/m^3)');
    ylabel('Position transversale relative à l''axe y - y_{axe} (cm)');
    title('Profils transversaux de masse volumique \rho(y - y_{axe})');
    legend('Location', 'best');

    % Graphique 3 : 4 profils transversaux de vitesse axiale u(y_rel)
    subplot(2, 2, 3); hold on; grid on;
    for i = 1:nx_q
        if ~any(isfinite(Pu(:, i))), continue; end
        plot(Pu(:, i), y_rel_cm, 'Color', couleurs_q(i, :), 'LineWidth', 1.5, 'DisplayName', labels_q{i});
    end
    yline(0, 'k:', 'HandleVisibility', 'off');
    xline(0, 'k-', 'HandleVisibility', 'off');
    set(gca, 'YDir', 'reverse'); ylim(ylim_rel_cm);
    xlabel('Vitesse axiale u (m/s)');
    ylabel('Position transversale relative à l''axe y - y_{axe} (cm)');
    title('Profils transversaux de vitesse axiale u(y - y_{axe})');
    legend('Location', 'best');

    % Graphique 4 : 4 profils transversaux de vitesse transversale v(y_rel)
    subplot(2, 2, 4); hold on; grid on;
    for i = 1:nx_q
        if ~any(isfinite(Pv(:, i))), continue; end
        plot(Pv(:, i), y_rel_cm, 'Color', couleurs_q(i, :), 'LineWidth', 1.5, 'DisplayName', labels_q{i});
    end
    yline(0, 'k:', 'HandleVisibility', 'off');
    xline(0, 'k-', 'HandleVisibility', 'off');
    set(gca, 'YDir', 'reverse'); ylim(ylim_rel_cm);
    xlabel('Vitesse transversale v (m/s)');
    ylabel('Position transversale relative à l''axe y - y_{axe} (cm)');
    title('Profils transversaux de vitesse transversale v(y - y_{axe})');
    legend('Location', 'best');

    sgtitle(sprintf('%s – Profils Tir %d (origine axe y = %.2f cm)', nom, tr.num_tir, tr.axe / echelle_cm), 'Interpreter', 'none');
    nom_fig = fullfile(sortie, sprintf('profils_tir%d.fig', tr.num_tir));
    savefig(fig_prof, nom_fig);
    fprintf('    Figure profils enregistrée : %s\n', nom_fig);
    if ~o.afficher, close(fig_prof); end

    % --- Export des champs moyens du tir (figure .fig/.png + données .mat) ---
    exporter_champs_moyens(champs(idx_c), tr, nom, sortie, vis, o.afficher, rho_inf);
end

% --- Chronogramme du/des tirs ---
av0_chr = [];
if ~isempty(d), av0_chr = av0; end
cols_chr = struct('pf', COL_PF, 'po', COL_PO, 'pc', COL_PC, 'm', COL_M);
fig_chr = tracer_chronogramme(d, tab, t_img, tirs, t_img_all, av0_chr, cols_chr, vis, ...
                              sprintf('%s – Chronogramme (%s)', nom, label_para), poussee_csv_t, poussee_csv_g);
nom_chr = fullfile(sortie, 'chronogramme_tirs');
savefig(fig_chr, [nom_chr '.fig']);
exportgraphics(fig_chr, [nom_chr '.png'], 'Resolution', 150);
fprintf('    Chronogramme enregistré : %s.(fig|png)\n', nom_chr);
if ~o.afficher, close(fig_chr); end

% --- Résumé texte (champ 'resume' de R) ---
for idx_c = 1:nT
    b = B_list(idx_c);
    L{end+1} = sprintf(['Tir %d : frames %d à %d | demi-angle = %s ° | poussée = %s N (tare %s g) | Pc = %s bar | ' ...
                        'débit cols = %s g/s | Isp = %s s | x_0 = %s cm | x(%.0f%% u_max) = %s cm | ' ...
                        'u_0 = %s m/s | débit sortie = %s g/s | R_déficit = %s mm'], ...
        b.tir, b.image_debut, b.image_fin, nd(b.demi_angle_deg, '%.2f'), nd(b.poussee_N, '%.3f'), ...
        nd(b.tare_poussee_g, '%.1f'), nd(b.P_chambre_bar, '%.2f'), nd(b.mdot_col_gps, '%.3f'), nd(b.Isp_s, '%.1f'), ...
        nd(b.fit_x0_cm, '%.1f'), 100 * o.seuil_jet, nd(b.x_seuil_jet_cm, '%.1f'), ...
        nd(b.u_axe_origine_ms, '%.1f'), nd(b.mdot_sortie_gps, '%.3f'), ...
        nd(b.demi_largeur_deficit_mm, '%.2f')); %#ok<AGROW>
end
cs_res = PHYS.cstar;
if ~isfinite(cs_res)
    g_res = PHYS.gamma;
    cs_res = sqrt(PHYS.Rgaz * PHYS.Tc) * (2 / (g_res + 1))^((g_res + 1) / (2 * (g_res - 1))) / sqrt(g_res);
end
L{end+1} = sprintf('Cols amont : carburant = %.2f mm | comburant = %.2f mm | c* = %.0f m/s', ...
                   PHYS.diamColCarb, PHYS.diamColComb, cs_res);
texte = strjoin(L, newline);
fprintf('%s\n', texte);

% --- Vidéo récapitulative sur [k_min_orig .. k_max_orig] ---
if o.video
    fichier_mp4 = fullfile(sortie, [nom_fich '_BOS.mp4']);
    vw = VideoWriter(fichier_mp4, 'MPEG-4');
    vw.FrameRate = 4; vw.Quality = 95;
    fv = figure('Visible', 'off', 'Position', [0 0 1920 1080], 'Color', 'w');
    axe_sous = round(axe_glob / SOUS);
    Gf_sous  = Gf * SOUS;
    taille_video = [];      % [hauteur largeur] imposée (paire) par la 1re frame
    video_ouverte = false;  % le fichier n'est ouvert qu'à la 1re frame réellement rendue

    try
        for k = 0:N-1
            f_num = frames_orig(k+1);
            fprintf('    [%s | Vidéo] Rendu frame %d (%d/%d)\n', label_para, f_num, k+1, N);
            clf(fv);
            u = petits(:,:,1,k+1); v = petits(:,:,2,k+1);
            dd = divergence(u, v, 2.5 / SOUS * 2); dd(~mp) = NaN;
            [rho_inst, ~, ~] = reconstruire_champs_2D(v, axe_sous, Gf_sous, rho_inf, PHYS, NaN, NaN);
            rho_inst(~mp) = NaN;

            if ~isempty(d)
                pc = valeur_a(d, COL_PC, t_img(k+1));
                allume = pc > SEUIL_PC;
                tpc = sprintf(' – Pc = %.2f bar', pc);
            else
                allume = amp(k+1) > 0.1; tpc = '';
            end
            tir_k = sh(k+1);
            txt_k = '';
            if tir_k > 0, txt_k = sprintf(' – Tir %d', tir_k); end
            if allume, txt_k = [txt_k ' – MOTEUR ALLUMÉ']; end %#ok<AGROW>
            titre = sprintf('%s [%s] – frame %d (t ≈ %.1f s)%s%s', nom, label_para, f_num, t_img(k+1), tpc, txt_k);

            subplot(3, 3, [1 4]); imagesc(lire_image(fich{k+1})); colormap(gca, gray(256)); axis image off; title('Image brute');
            subplot(3, 3, [2 5]); imagesc(dd, [-1 1] * 0.025 * SOUS); colormap(gca, gray(256)); axis image off; title('Rendu strioscopie');
            carte_scalaire(subplot(3, 3, [3 6]), rho_inst, 'Masse volumique ρ (kg/m³)', parula(256), [0.1*rho_inf, 1.1*rho_inf]);

            subplot(3, 3, 7:9); hold on; grid on;
            plot(t_img, amp, '-', 'Color', [0.75 0.75 0.75]);
            plot(t_img(1:k+1), amp(1:k+1), 'o-', 'Color', [0.12 0.37 0.68], 'LineWidth', 2, 'MarkerSize', 4);
            xline(t_img(k+1), 'r', 'LineWidth', 2);
            xlabel('temps (s)'); ylabel('|amplitude BOS| (px)');

            sgtitle(titre, 'Interpreter', 'none', 'Color', [0.7 0.15 0.12] * allume + [0.2 0.2 0.2] * ~allume, 'FontSize', 16);
            drawnow;

            cdata = getframe(fv).cdata;
            if isempty(taille_video)
                taille_video = 2 * floor(size(cdata, [1 2]) / 2);   % H.264 exige des dimensions paires
                open(vw); video_ouverte = true;
            end
            if size(cdata, 1) ~= taille_video(1) || size(cdata, 2) ~= taille_video(2)
                cdata = imresize(cdata, taille_video);
            end
            writeVideo(vw, cdata);
        end
    catch ME
        if video_ouverte, close(vw); end
        if isvalid(fv), close(fv); end
        rethrow(ME);
    end
    close(vw); close(fv);
    fprintf('    Vidéo enregistrée (frames %d à %d) : %s\n', ...
            frames_orig(1), frames_orig(end), fichier_mp4);
end

R = struct('nom', nom, 'nom_fich', nom_fich, 'nom_essai', nom_essai, 'sortie', sortie, 'parabole', o.parabole_info, 'config_g', o.config_g, ...
           't_img', t_img, 'frames_orig', frames_orig, 'tableau', tab, 'donnees_csv', d, ...
           'resume', texte, 'bilan', struct2table(B_list), 'tirs', tirs, 'demi_angles', angles_all, ...
           'champs', champs, 'masque', masque, 'axe', axe_glob, 'images_reference', ref_orig, ...
           'profils_x', xs_quart, 'profils_y', y, 'profils_rho', {Prho_cell}, ...
           'profils_u', {Pu_cell}, 'profils_v', {Pv_cell}, 'phys', PHYS, ...
           'tares_poussee_g', tares_g, 'fit_jet', {Fjet_cell}, 'lignes_absolu', lignes_absolu);
end

% --- Fonctions auxiliaires ---
function im = lire_image(f)
im = imread(f);
if ndims(im) == 3, im = rgb2gray(im); end
if isa(im, 'uint16'), im = single(im) / 256; else, im = single(im); end
end

function d = lire_csv(f)
opts = detectImportOptions(f, 'Delimiter', ';', 'DecimalSeparator', ',', 'VariableNamingRule', 'preserve');
opts = setvartype(opts, 'Date / Heure', 'char');
if ismember('État EV1 - Fuel', opts.VariableNames), opts = setvartype(opts, 'État EV1 - Fuel', 'char'); end
d = readtable(f, opts);
for v = 1:width(d)
    nom = d.Properties.VariableNames{v};
    if ismember(nom, {'Date / Heure', 'État EV1 - Fuel', 'État EV2 - Oxydant'}), continue; end
    x = d.(nom);
    if ~isnumeric(x), d.(nom) = str2double(strrep(string(x), ',', '.')); end
end
ta = datetime(d.('Date / Heure'), 'InputFormat', 'yyyy-MM-dd HH:mm:ss.SSS');
d.t = seconds(ta - ta(1));
end

function v = valeur_a(d, col, t)
if ~ismember(col, d.Properties.VariableNames), v = NaN; return; end
[~, i] = min(abs(d.t - t)); v = d.(col)(i);
end

function q = pct(x, p)
x = sort(x(~isnan(x))); if isempty(x), q = NaN; return; end
q = interp1(linspace(0, 100, numel(x)), double(x), p);
end

function [us, vs, dx0, dy0] = champ_depl(fichier, of, refN, masque, XX, YY, lissage)
im = lire_image(fichier) / 255;
reset(of); estimateFlow(of, refN); fl = estimateFlow(of, im);
[ru, rv, dx0, dy0] = retirer_mouvement(single(fl.Vx), single(fl.Vy), masque, XX, YY);
us = imgaussfilt(ru, lissage); vs = imgaussfilt(rv, lissage);
us(~masque) = NaN; vs(~masque) = NaN;
end

function [acc, acc2] = ajouter(acc, acc2, us, vs)
a = cat(3, us, vs); a(isnan(a)) = 0;
acc = acc + double(a); acc2 = acc2 + double(a).^2;
end

function c = finaliser(acc, acc2, n, masque)
M = single(acc / n); S = single(sqrt(max(acc2 / n - (acc / n).^2, 0)));
M(repmat(~masque, 1, 1, 2)) = NaN; S(repmat(~masque, 1, 1, 2)) = NaN;
c = struct('dx_moy', M(:,:,1), 'dy_moy', M(:,:,2), 'dx_rms', S(:,:,1), 'dy_rms', S(:,:,2), ...
           'rho_moy', [], 'u_moy', [], 'v_moy', []);
end

function [ru, rv, dx0, dy0] = retirer_mouvement(u, v, masque, XX, YY)
[H, W] = size(u);
s4 = false(H, W); s4(1:4:end, 1:4:end) = true;
sel = masque;
for passe = 1:2
    s = sel & s4;
    A = [ones(nnz(s), 1), double(XX(s)), double(YY(s))];
    cu = A \ double(u(s)); cv = A \ double(v(s));
    ru = u - single(cu(1) + cu(2) * XX + cu(3) * YY);
    rv = v - single(cv(1) + cv(2) * XX + cv(3) * YY);
    r = hypot(ru, rv); rm = r(masque);
    seuil = median(rm) + 3 * 1.4826 * median(abs(rm - median(rm)));
    sel = masque & (r < max(seuil, 0.02));
end
dx0 = cu(1) + cu(2) * W / 2 + cu(3) * H / 2;
dy0 = cv(1) + cv(2) * W / 2 + cv(3) * H / 2;
end

function [axe, ecart] = detecter_axe(dy, x, y1, y2)
pr = mean(dy(:, max(1, x-25):min(size(dy,2), x+24)), 2, 'omitnan'); pr(isnan(pr)) = 0;
pr = smoothdata(pr, 'gaussian', 25);
[~, imn] = min(pr(y1:y2)); [~, imx] = max(pr(y1:y2));
axe = round((imn + imx) / 2) + y1 - 1; ecart = abs(imx - imn);
end

function a = amplitude(dy, x, axe, bas, haut, f)
xs = max(1, floor((x - 25) / f) + 1):min(size(dy,2), floor((x + 25) / f));
rb = max(1, floor((axe + bas(1)) / f) + 1):min(size(dy,1), floor((axe + bas(2)) / f));
rh = max(1, floor((axe - haut(2)) / f) + 1):min(size(dy,1), floor((axe - haut(1)) / f));
B = dy(rb, xs); Hh = dy(rh, xs);
a = mean(B(:), 'omitnan') - mean(Hh(:), 'omitnan');
end

function dv = divergence(u, v, sigma)
u(isnan(u)) = 0; v(isnan(v)) = 0;
[dudx, ~] = gradient(u); [~, dvdy] = gradient(v);
dv = imgaussfilt(dudx + dvdy, sigma);
end

function carte(ax, z, titre, cmap, sym)
axes(ax); %#ok<LAXES>
l = pct(abs(z(:)), 99.7);
if ~isfinite(l) || l <= 0, l = 1; end
if sym, cl = [-l l]; else, cl = [0 l]; end
imagesc(ax, z, 'AlphaData', ~isnan(z));
set(ax, 'CLim', cl); axis(ax, 'image', 'off'); colormap(ax, cmap); colorbar(ax); title(ax, titre, 'Interpreter', 'none');
end

function carte_scalaire(ax, z, titre, cmap, lim_force)
axes(ax); %#ok<LAXES>
z = double(z); val = z(isfinite(z));
if isempty(val)
    imagesc(ax, zeros(size(z))); colormap(ax, cmap); colorbar(ax);
    title(ax, [titre ' (indisponible)'], 'Interpreter', 'none'); return;
end
if ~isempty(lim_force) && numel(lim_force) == 2 && all(isfinite(lim_force)) && lim_force(2) > lim_force(1)
    cl = lim_force;
else
    val_pos = val(val > 0); if isempty(val_pos), val_pos = val; end
    mx = pct(val_pos, 99.5); if ~isfinite(mx) || mx <= 0, mx = max(val_pos); end
    if mx <= 0, mx = 1; end
    cl = [0 mx];
end
imagesc(ax, z, 'AlphaData', isfinite(z));
set(ax, 'CLim', cl); axis(ax, 'image', 'off'); colormap(ax, cmap); colorbar(ax); title(ax, titre, 'Interpreter', 'none');
end

function bande(ax, lim, col, alpha)
yl = ylim(ax);
h = patch(ax, [lim(1) lim(2) lim(2) lim(1)], [yl(1) yl(1) yl(2) yl(2)], col, 'FaceAlpha', alpha, ...
          'EdgeColor', 'none', 'HandleVisibility', 'off');
uistack(h, 'bottom'); ylim(ax, yl);
end

function iv = intervalles_ouverts(t, ouvert, gap, dmin)
t = t(:); ouvert = double(ouvert(:));
dif = diff([0; ouvert; 0]);
i1 = find(dif == 1); i2 = find(dif == -1);
if isempty(i1), iv = zeros(0, 2); return; end
iv = [t(i1), t(min(i2, numel(t)))];
s = 1;
while s < size(iv, 1)
    if iv(s+1, 1) - iv(s, 2) < gap
        iv(s, 2) = iv(s+1, 2); iv(s+1, :) = [];
    else
        s = s + 1;
    end
end
iv = iv(iv(:, 2) - iv(:, 1) >= dmin, :);
end

function w = fenetre_plateau(d, iv, t_img, marge, col_pc, N)
t0 = iv(1); t1 = iv(2); ta = t0 + marge(1);
if ismember(col_pc, d.Properties.VariableNames)
    dans = d.t >= t0 & d.t <= t1;
    if nnz(dans) >= 5
        pc = d.(col_pc)(dans); tt = d.t(dans);
        avant = d.(col_pc)(d.t >= t0 - 0.3 & d.t < t0 - 0.05);
        if isempty(avant), avant = min(pc); end
        base = median(avant);
        niveau = median(pc(tt >= t0 + 0.5 * (t1 - t0)));
        if niveau - base > 0.3
            i90 = find(pc >= base + 0.9 * (niveau - base), 1);
            if ~isempty(i90), ta = tt(i90) + marge(1); end
        end
    end
end
tb = t1 - marge(2);
k1 = find(t_img >= ta, 1) - 1; k2 = find(t_img <= tb, 1, 'last') - 1;
if isempty(k1) || isempty(k2) || k2 - k1 < 1
    k1 = find(t_img >= t0, 1) - 1; k2 = find(t_img <= t1, 1, 'last') - 1;
end
if isempty(k1) || isempty(k2) || k2 < k1
    [~, km] = min(abs(t_img - (t0 + t1) / 2)); k1 = km - 1; k2 = km - 1;
end
w = [max(k1, 0), min(k2, N - 1)];
end

function yq = raffiner(pr, i)
if i <= 1 || i >= numel(pr), yq = i; return; end
a = pr(i-1); b = pr(i); c = pr(i+1); den = a - 2*b + c;
if den == 0, yq = i; else, yq = i + 0.5 * (a - c) / den; end
end

function [yh, yb, pp, ok] = lobes_station(pr, yz)
pr = pr(:); pr(isnan(pr)) = 0; pr = smoothdata(pr, 'gaussian', 25);
[vmn, imn] = min(pr(yz)); [vmx, imx] = max(pr(yz));
imn = imn + yz(1) - 1; imx = imx + yz(1) - 1;
yn = raffiner(pr, imn); yx = raffiner(pr, imx);
yh = min(yn, yx); yb = max(yn, yx); pp = vmx - vmn; ok = (vmn < 0) && (vmx > 0);
end

function [pente, ord, sepente] = regr_lin(x, y)
x = x(:); y = y(:); n = numel(x); xc = x - mean(x);
pente = sum(xc .* (y - mean(y))) / sum(xc .^ 2);
ord = mean(y) - pente * mean(x);
res = y - (ord + pente * x);
if n > 2, sepente = sqrt(sum(res .^ 2) / (n - 2) / sum(xc .^ 2)); else, sepente = NaN; end
end

function A = angle_jet(dy, plage, H)
A = struct('x', [], 'yh', [], 'yb', [], 'pb', NaN, 'ib', NaN, 'pm', NaN, 'im', NaN, ...
           'demi', NaN, 'total', NaN, 'incert', NaN, 'incl', NaN, 'n', 0);
W = size(dy, 2); xs = plage(1):50:plage(2); xs = xs(xs - 25 >= 1 & xs + 24 <= W); nx = numel(xs);
if nx < 3, return; end
yz = floor(H/5):floor(4*H/5); yh = nan(nx, 1); yb = nan(nx, 1); pp = nan(nx, 1); ok = false(nx, 1);
for i = 1:nx
    pr = mean(dy(:, xs(i)-25:xs(i)+24), 2, 'omitnan');
    [yh(i), yb(i), pp(i), ok(i)] = lobes_station(pr, yz);
end
b = (yb - yh) / 2; mid = (yb + yh) / 2; x = xs(:);
ok = ok & pp >= 0.3 * max(pp) & b > 5;
if nnz(ok) < 3, return; end
[pb, ib, sb] = regr_lin(x(ok), b(ok));
res = b - (ib + pb * x);
seuil = max(3 * 1.4826 * median(abs(res(ok) - median(res(ok)))), 1.5);
ok2 = ok & abs(res) <= seuil;
if nnz(ok2) >= 3, ok = ok2; [pb, ib, sb] = regr_lin(x(ok), b(ok)); end
[pm, ordm] = regr_lin(x(ok), mid(ok));
A.x = x(ok); A.yh = yh(ok); A.yb = yb(ok); A.pb = pb; A.ib = ib; A.pm = pm; A.im = ordm;
A.demi = atand(pb); A.total = 2 * A.demi; A.incert = (180 / pi) * sb / (1 + pb^2); A.incl = atand(pm); A.n = nnz(ok);
end

function [rho_map, u_map, v_map, info_champ] = reconstruire_champs_2D(dy_moy, axe_defaut, Gf, rho_inf, PHYS, F, mdot_col)
[H, W] = size(dy_moy);
rho_map = repmat(single(rho_inf), H, W);
u_map   = zeros(H, W, 'single');
v_map   = zeros(H, W, 'single');
y_vec   = (1:H)';
yz      = max(1, floor(H/5)):min(H, floor(4*H/5));
dx_m = 1e-3 / PHYS.echelle_2;
Ae   = pi / 4 * (PHYS.diamSortie * 1e-3)^2;
pa   = PHYS.Patm;
corr = 0; if isfinite(PHYS.pSortie) && isfinite(Ae), corr = (PHYS.pSortie - pa) * Ae; end
F_eff = F - corr;
dy_clean = dy_moy; dy_clean(isnan(dy_clean)) = 0;
dy_lisse = imgaussfilt(dy_clean, [2 8]);
yc_brut = nan(1, W); pp_vec = zeros(1, W);
for x = 1:W
    pr = dy_lisse(:, x); if all(pr == 0), continue; end
    [yh, yb, pp, ok] = lobes_station(pr, yz);
    if ok, yc_brut(x) = (yh + yb) / 2; pp_vec(x) = pp; end
end
valides = isfinite(yc_brut) & (pp_vec >= 0.2 * max([pp_vec 0]));
if nnz(valides) >= 5
    yc_x = interp1(find(valides), yc_brut(valides), 1:W, 'linear', 'extrap');
    yc_x = smoothdata(yc_x, 'gaussian', 150); yc_x = min(max(yc_x, 20), H - 20);
else
    yc_x = repmat(axe_defaut, 1, W);
end
% passe 1 : profils radiaux par colonne, deficit global D0 et regime du jet
prof_r = cell(1, W); prof_drho = cell(1, W); prof_def = cell(1, W); prof_lum = false(1, W);
D0 = 0;
for x = 1:W
    pr = dy_lisse(:, x); if all(pr == 0), continue; end
    yc = yc_x(x); [r, drho] = densite_radiale_col(pr, yc, Gf); if isempty(r), continue; end
    prof_r{x} = r; prof_drho{x} = drho;
    deficit = max(-drho, 0);
    if max(deficit) < 0.05 * (max(abs(drho)) + eps)
        deficit = max(drho, 0);
    else
        prof_lum(x) = true;
    end
    prof_def{x} = deficit;
    D0 = max(D0, max(deficit));
end
% densite physique du gaz ejecte a la pression ambiante (helium : Patm/(R*T0))
rho_gaz = NaN;
if isfinite(PHYS.Patm) && isfinite(PHYS.R) && isfinite(PHYS.T0)
    rho_gaz = PHYS.Patm / (PHYS.R * PHYS.T0);
end
if ~(isfinite(rho_gaz) && rho_gaz > 0 && D0 > 0 && rho_gaz < rho_inf)
    rho_gaz = NaN;
end

% passe 2 : cartes de densite et de vitesse
R_half_0 = NaN;
for x = 1:W
    pr = dy_lisse(:, x); if all(pr == 0), continue; end
    if isempty(prof_r{x}), continue; end
    yc = yc_x(x);
    r = prof_r{x}; drho = prof_drho{x};
    r_col = abs(y_vec - yc); dr_col = interp1(r, drho, r_col, 'linear', 0);
    rho_rad = max(rho_inf + drho, 0.05 * rho_inf); rho_col = max(rho_inf + dr_col, 0.05 * rho_inf);
    rho_map(:, x) = single(rho_col);
    phi_r = smoothdata(prof_def{x}, 'gaussian', 9); pmax = max(phi_r); if pmax <= 0, continue; end
    phi_r = phi_r / pmax; r_m = r * dx_m;
    % rayon a 50 % du deficit (demi-largeur du coeur du jet)
    idx_h = find(phi_r < 0.5, 1, 'first');
    R_half_m = NaN;
    if ~isempty(idx_h) && idx_h > 1
        f_0 = phi_r(idx_h - 1); f_1 = phi_r(idx_h);
        w = (0.5 - f_0) / min(f_1 - f_0, -eps);
        R_half_m = r_m(idx_h - 1) + w * (r_m(idx_h) - r_m(idx_h - 1));
        if ~(isfinite(R_half_m) && R_half_m >= 0 && R_half_m <= r_m(end) + dx_m)
            R_half_m = NaN;
        end
    end
    if isnan(R_half_0) && isfinite(R_half_m), R_half_0 = R_half_m; end
    % Gaussienne contrainte au coeur : annule l'influence des halos larges et faibles
    if isfinite(R_half_m) && R_half_m > 2 * dx_m
        phi_r = exp(-log(2) * (r_m / (R_half_m / 1.2)).^2);
    end
    % melange physique : l'echelle ne depend que de la forme (largeur), pas de
    % l'amplitude calibree BOS ; la dilution en aval est respectee via D0
    if prof_lum(x) && isfinite(rho_gaz)
        rho_phys = rho_inf - (phi_r * (pmax / D0)) * (rho_inf - rho_gaz);
    else
        rho_phys = rho_rad;
    end
    if numel(r_m) >= 2
        if isfinite(F_eff) && F_eff > 0
            integrale_qdm = 2 * pi * trapz(r_m, rho_phys .* (phi_r.^2) .* r_m);
            if integrale_qdm > 0
                U0 = sqrt(F_eff / integrale_qdm);
                u_map(:, x) = single(U0 * interp1(r, phi_r, r_col, 'linear', 0));
            end
        elseif isfinite(mdot_col) && mdot_col > 0
            integrale_masse = 2 * pi * trapz(r_m, rho_phys .* phi_r .* r_m);
            if integrale_masse > 0
                U0 = mdot_col / integrale_masse;
                u_map(:, x) = single(U0 * interp1(r, phi_r, r_col, 'linear', 0));
            end
        else
            u_map(:, x) = single(100 * interp1(r, phi_r, r_col, 'linear', 0));
        end
    end
end
rho_map = imgaussfilt(rho_map, [1.5 3]);
u_map   = imgaussfilt(u_map,   [1.5 3]);
info_champ = struct('R_half_mm', R_half_0 * 1e3);

% Vitesse transversale v(x,y) par conservation de masse axisymétrique :
% d/dr(r * rho * v) = - r * d/dx(rho * u)
flux_x = double(rho_map) .* double(u_map);
dflux_dx = zeros(H, W);
dflux_dx(:, 2:end-1) = (flux_x(:, 3:end) - flux_x(:, 1:end-2)) / (2 * dx_m);
dflux_dx(:, 1) = (flux_x(:, 2) - flux_x(:, 1)) / dx_m;
dflux_dx(:, end) = (flux_x(:, end) - flux_x(:, end-1)) / dx_m;
for x = 1:W
    yc = yc_x(x);
    r_signed = double(y_vec) - yc;
    r_abs = abs(r_signed);
    rho_col = max(double(rho_map(:, x)), 0.05 * rho_inf);
    r_m_abs = r_abs * dx_m;
    integrand = r_m_abs .* dflux_dx(:, x);
    % Intégration de 0 vers +r (en dessous de l'axe) et de 0 vers -r (au dessus)
    idx_bas  = find(y_vec >= round(yc));
    idx_haut = flipud(find(y_vec < round(yc)));
    if numel(idx_bas) >= 2
        int_bas = cumtrapz(r_m_abs(idx_bas), integrand(idx_bas));
        denom_b = max(r_m_abs(idx_bas), dx_m) .* rho_col(idx_bas);
        v_b = -int_bas ./ denom_b;
        v_b(1) = 0;
        v_map(idx_bas, x) = single(v_b);
    end
    if numel(idx_haut) >= 2
        int_haut = cumtrapz(r_m_abs(idx_haut), integrand(idx_haut));
        denom_h  = max(r_m_abs(idx_haut), dx_m) .* rho_col(idx_haut);
        v_h = int_haut ./ denom_h; % signe opposé vers le haut (y décroissant)
        v_map(idx_haut, x) = single(v_h);
    end
end
v_map = imgaussfilt(v_map, [1.5 3]);

masque_valide = isfinite(dy_moy);
rho_map(~masque_valide) = NaN;
u_map(~masque_valide)   = NaN;
v_map(~masque_valide)   = NaN;
end

function [r, drho] = densite_radiale_col(pr, yc, Gf)
pr = pr(:); H = numel(pr); y = (1:H)'; Rmax = floor(min(yc - 1, H - yc)); r = []; drho = [];
if ~(Rmax > 10), return; end
rr = (0:Rmax)';
Gp = (interp1(y, pr, yc + rr, 'linear', 0) - interp1(y, pr, yc - rr, 'linear', 0)) / 2; Gp(1) = 0;
J = numel(Gp); if J < 10, return; end
Gext = [-flipud(Gp(2:end)); Gp]; Gext = smoothdata(Gext, 'gaussian', 15); Gp = Gext(J:end); rr = rr(1:J);
q = Gp ./ max(rr, 1); q(1) = q(2); dd = zeros(J, 1);
for i = 1:J-1
    umax = sqrt((J - 1)^2 - rr(i)^2); if umax <= 0, continue; end
    u = (0:0.5:umax)'; dd(i) = trapz(u, interp1(rr, q, sqrt(rr(i)^2 + u.^2), 'linear', 0));
end
r = rr; drho = -Gf * dd / pi;
end

function rho_e = rho_section(r, drho, Re, rho_inf)
Re = min(Re, r(end)); m = r <= Re; rq = [r(m); Re]; dq = [drho(m); interp1(r, drho, Re, 'linear', 0)];
rho_e = rho_inf + 2 / Re^2 * trapz(rq, dq .* rq);
end

function Q = bilan_physique(PHYS, F, Pc_bar, Pf_bar, Po_bar, base_pc_bar, rho_e, G0, lignes_absolu)
Q = struct('mdot_col', NaN, 'mdot_bos', NaN, 'mdot_carb', NaN, 'mdot_comb', NaN, 'c_eq', NaN, 'Isp', NaN, ...
           'u_poussee', NaN, 'u_bos_masse', NaN, 'u_bos_qdm', NaN, 'cstar', NaN);
At = pi / 4 * (PHYS.diamCol * 1e-3)^2; Ae = pi / 4 * (PHYS.diamSortie * 1e-3)^2; pa = PHYS.Patm;
if isnan(PHYS.capteurAbsolu), absolu = base_pc_bar > 0.6; else, absolu = logical(PHYS.capteurAbsolu); end
if nargin < 9 || isempty(lignes_absolu) || isnan(lignes_absolu), lignes_absolu = absolu; end
Pc = Pc_bar * 1e5; if ~absolu, Pc = Pc + pa; end
cs = PHYS.cstar;
if isnan(cs) && all(isfinite([PHYS.gamma PHYS.Rgaz PHYS.Tc]))
    g = PHYS.gamma; Gam = sqrt(g) * (2 / (g + 1))^((g + 1) / (2 * (g - 1)));
    cs = sqrt(PHYS.Rgaz * PHYS.Tc) / Gam;
end
Q.cstar = cs;

% Débits fixés par les cols soniques amont (carburant / comburant) :
% mdot = P_ligne_abs * At_col / c*, seulement si le col est effectivement sonique
% (rapport de pression supérieur au rapport critique).
ratio_c = NaN;
if isfinite(PHYS.gamma), ratio_c = (2 / (PHYS.gamma + 1))^(-PHYS.gamma / (PHYS.gamma - 1)); end
AtC = pi / 4 * (PHYS.diamColCarb * 1e-3)^2;
AtO = pi / 4 * (PHYS.diamColComb * 1e-3)^2;
csc = PHYS.cstarCarb; if ~isfinite(csc), csc = cs; end
cso = PHYS.cstarComb; if ~isfinite(cso), cso = cs; end
Pf = Pf_bar * 1e5; if ~lignes_absolu, Pf = Pf + pa; end
Po = Po_bar * 1e5; if ~lignes_absolu, Po = Po + pa; end
P_ref = max(Pc, pa);
if isfinite(Pf) && (~isfinite(ratio_c) || Pf > ratio_c * P_ref)
    Q.mdot_carb = debit_sonique(Pf, AtC, PHYS.gamma, PHYS.Rgaz, PHYS.Tc, csc);
end
if isfinite(Po) && (~isfinite(ratio_c) || Po > ratio_c * P_ref)
    Q.mdot_comb = debit_sonique(Po, AtO, PHYS.gamma, PHYS.Rgaz, PHYS.Tc, cso);
end

% Repli : modèle orifice subsonique CdA (ancien comportement)
dpf = (Pf_bar - Pc_bar) * 1e5; dpo = (Po_bar - Pc_bar) * 1e5;
if ~isfinite(Q.mdot_carb) && isfinite(PHYS.CdA_carb) && isfinite(PHYS.rho_carb) && dpf > 0
    Q.mdot_carb = PHYS.CdA_carb * 1e-6 * sqrt(2 * PHYS.rho_carb * dpf);
end
if ~isfinite(Q.mdot_comb) && isfinite(PHYS.CdA_comb) && isfinite(PHYS.rho_comb) && dpo > 0
    Q.mdot_comb = PHYS.CdA_comb * 1e-6 * sqrt(2 * PHYS.rho_comb * dpo);
end

% Le débit total injecté par les cols amont fixe le débit massique (il remplace
% l'évaluation théorique au col d'éjection à la pression chambre).
if isfinite(Q.mdot_carb) && isfinite(Q.mdot_comb)
    Q.mdot_col = Q.mdot_carb + Q.mdot_comb;
elseif isfinite(Q.mdot_carb)
    Q.mdot_col = Q.mdot_carb;
elseif isfinite(Q.mdot_comb)
    Q.mdot_col = Q.mdot_comb;
end

corr = 0; if isfinite(PHYS.pSortie) && isfinite(Ae), corr = (PHYS.pSortie - pa) * Ae; end
if isfinite(Q.mdot_col) && Q.mdot_col > 0 && isfinite(F)
    Q.c_eq = F / Q.mdot_col; Q.Isp = Q.c_eq / G0; Q.u_poussee = (F - corr) / Q.mdot_col;
    if isfinite(rho_e) && rho_e > 0 && isfinite(Ae), Q.u_bos_masse = Q.mdot_col / (rho_e * Ae); end
end
if isfinite(rho_e) && rho_e > 0 && isfinite(Ae) && isfinite(F) && F - corr > 0
    Q.u_bos_qdm = sqrt((F - corr) / (rho_e * Ae)); Q.mdot_bos = rho_e * Ae * Q.u_bos_qdm;
end
end

function m = debit_sonique(P0_abs, At, gamma, Rgaz, T0, cstar)
% Débit massique sonique isentropique (gaz parfait) au col.
m = NaN;
if ~(isfinite(At) && At > 0 && isfinite(P0_abs) && P0_abs > 0), return; end
if isfinite(cstar) && cstar > 0
    m = P0_abs * At / cstar;
elseif isfinite(gamma) && isfinite(Rgaz) && isfinite(T0) && gamma > 1 && Rgaz > 0 && T0 > 0
    Gam = sqrt(gamma) * (2 / (gamma + 1))^((gamma + 1) / (2 * (gamma - 1)));
    m = P0_abs * At * Gam / sqrt(Rgaz * T0);
end
end

function s = nd(x, f)
if isfinite(x), s = sprintf(f, x); else, s = 'n/d'; end
end

function fig = tracer_chronogramme(d, tab, t_img, tirs, t_img_all, av0, cols, vis, titre, pouss_t, pouss_g)
% Chronogramme : pressions, poussée, accélération Z et amplitude BOS en fonction du temps,
% avec les fenêtres d'ouverture des électrovannes et les fenêtres de moyenne de chaque tir.
col_ev  = [0.80 0.90 1.00];   % tir : EV ouvertes
col_moy = [1.00 0.88 0.65];   % fenêtre de moyenne BOS
t_lim = [t_img(1) - 0.5, t_img(end) + 0.5];
noms_d = {}; if ~isempty(d), noms_d = d.Properties.VariableNames; end
fig = figure('Visible', vis, 'Position', [60 60 1500 950], 'Color', 'w');
nrow = 1; if ~isempty(d), nrow = 4; end
ax = gobjects(nrow, 1);
k_ax = 0;

if ~isempty(d)
    in_lim = d.t >= t_lim(1) & d.t <= t_lim(2);
    % 1. Pressions
    k_ax = k_ax + 1; ax(k_ax) = subplot(nrow, 1, k_ax); hold on; grid on;
    defs = {cols.pf, 'P carburant', [0.85 0.33 0.10]; cols.po, 'P comburant', [0.00 0.45 0.74]; ...
            cols.pc, 'P chambre',   [0.47 0.67 0.19]};
    for i = 1:size(defs, 1)
        if ismember(defs{i, 1}, noms_d)
            plot(d.t(in_lim), d.(defs{i, 1})(in_lim), 'Color', defs{i, 3}, 'LineWidth', 1.4, 'DisplayName', defs{i, 2});
        end
    end
    ylabel('Pression (bar)'); title('Pressions');
    % 2. Poussée normalisée (tare amont de chaque tir, supposée poussée nulle)
    k_ax = k_ax + 1; ax(k_ax) = subplot(nrow, 1, k_ax); hold on; grid on;
    if ~isempty(pouss_t)
        inl = pouss_t >= t_lim(1) & pouss_t <= t_lim(2);
        plot(pouss_t(inl), pouss_g(inl), 'Color', [0.49 0.18 0.56], 'LineWidth', 1.4);
        ylabel('Poussée normalisée (g)'); title('Poussée (tare amont par tir)');
    elseif ismember(cols.m, noms_d)
        base = 0;
        if ~isempty(av0) && ismember(cols.m, av0.Properties.VariableNames), base = median(av0.(cols.m), 'omitnan'); end
        plot(d.t(in_lim), d.(cols.m)(in_lim) - base, 'Color', [0.49 0.18 0.56], 'LineWidth', 1.4);
        ylabel('Poussée (g)'); title('Poussée');
    end
    % 3. Accélération Z
    k_ax = k_ax + 1; ax(k_ax) = subplot(nrow, 1, k_ax); hold on; grid on;
    if ismember('Accel Z (g)', noms_d)
        plot(d.t(in_lim), d.('Accel Z (g)')(in_lim), 'Color', [0.30 0.30 0.30], 'LineWidth', 1.2);
    end
    ylabel('Accél. Z (g)'); title('Accélération Z');
end
% 4. Amplitude BOS
k_ax = k_ax + 1; ax(k_ax) = subplot(nrow, 1, k_ax); hold on; grid on;
plot(t_img, tab.amplitude_entree_px, '-o', 'Color', [0.12 0.37 0.68], 'LineWidth', 1.4, 'MarkerSize', 3, 'DisplayName', 'entrée');
plot(t_img, tab.amplitude_aval_px,   '-o', 'Color', [0.85 0.33 0.10], 'LineWidth', 1.4, 'MarkerSize', 3, 'DisplayName', 'aval');
ylabel('Amplitude BOS (px)'); xlabel('Temps (s)'); title('Amplitude BOS');

for i = 1:nrow
    xlim(ax(i), t_lim);
    for q = 1:numel(tirs)
        if all(isfinite([tirs(q).t_on tirs(q).t_off]))
            bande(ax(i), [tirs(q).t_on tirs(q).t_off], col_ev, 0.6);
        end
        w = min(max(tirs(q).moy_orig + 1, 1), numel(t_img_all));
        bande(ax(i), t_img_all(w)', col_moy, 0.6);
    end
end
% étiquettes des tirs sur le premier graphique
yl = ylim(ax(1));
for q = 1:numel(tirs)
    if all(isfinite([tirs(q).t_on tirs(q).t_off]))
        xt = mean([tirs(q).t_on tirs(q).t_off]);
    else
        xt = mean(t_img_all(min(max(tirs(q).moy_orig + 1, 1), numel(t_img_all))));
    end
    text(ax(1), xt, yl(2), sprintf('Tir %d', tirs(q).num_tir), 'HorizontalAlignment', 'center', ...
         'VerticalAlignment', 'top', 'FontWeight', 'bold');
end
if ~isempty(d), legend(ax(1), 'show', 'Location', 'northeast'); end
legend(ax(nrow), 'show', 'Location', 'northeast');
sgtitle(sprintf('%s   [bleu : EV ouvertes | orange : fenêtre de moyenne BOS]', titre), 'Interpreter', 'none');
end

function exporter_champs_moyens(c, tr, nom, sortie, vis, afficher, rho_inf)
% Export des champs moyens d'un tir : figure (.fig + .png) et données (.mat).
cm_div = [linspace(0, 1, 128)' linspace(0, 1, 128)' ones(128, 1); ones(128, 1) linspace(1, 0, 128)' linspace(1, 0, 128)'];
fig = figure('Visible', vis, 'Position', [60 60 1700 900], 'Color', 'w');
rms_tot = hypot(c.dx_rms, c.dy_rms);
carte(subplot(2, 3, 1), c.dx_moy, 'Déplacement moyen dx (px)', cm_div, true);
carte(subplot(2, 3, 2), c.dy_moy, 'Déplacement moyen dy (px)', cm_div, true);
carte(subplot(2, 3, 3), rms_tot,  'Fluctuation RMS |d| (px)', parula(256), false);
if ~isempty(c.rho_moy) && any(isfinite(c.rho_moy(:)))
    carte_scalaire(subplot(2, 3, 4), c.rho_moy, 'Masse volumique moyenne ρ (kg/m³)', parula(256), [0.1 * rho_inf, 1.1 * rho_inf]);
    carte(subplot(2, 3, 5), c.u_moy, 'Vitesse axiale moyenne u (m/s)', parula(256), false);
    carte(subplot(2, 3, 6), c.v_moy, 'Vitesse transversale moyenne v (m/s)', cm_div, true);
end
sgtitle(sprintf('%s – Champs moyens Tir %d (axe y = %d px)', nom, tr.num_tir, tr.axe), 'Interpreter', 'none');
base = fullfile(sortie, sprintf('champs_moyens_tir%d', tr.num_tir));
savefig(fig, [base '.fig']);
exportgraphics(fig, [base '.png'], 'Resolution', 150);
ch = c; ch.tir = tr.num_tir; ch.axe_px = tr.axe; ch.fenetre_frames = tr.moy_orig; %#ok<NASGU>
save([base '.mat'], 'ch');
fprintf('    Champs moyens enregistrés : %s.(fig|png|mat)\n', base);
if ~afficher, close(fig); end
end

function tr_ = tare_locale(tt, t_on_list, tares_g)
% Tare de poussée associée à l'instant tt : celle du dernier tir déjà ouvert
% (avant le premier tir, celle du premier tir).
k = find(t_on_list <= tt + 1e-9, 1, 'last');
if isempty(k), k = 1; end
tr_ = tares_g(min(k, numel(tares_g)));
if ~isfinite(tr_), tr_ = 0; end
end

function F = fit_jet_u(x_cm, u_axe, seuil)
% Ajustement de la décroissance axiale de vitesse par u(x) = A/(x - x0),
% x0 étant l'origine virtuelle du jet. x_seuil : abscisse axiale où la vitesse
% atteint seuil * u_max (hauteur/longueur du jet pour le seuil donné).
F = struct('ok', false, 'A', NaN, 'x0', NaN, 'umax', NaN, 'x_umax', NaN, ...
           'seuil', NaN, 'x_seuil', NaN, 'u_fit', [], 'x_fit', []);
seuil = double(seuil);
if ~(isfinite(seuil) && seuil > 0 && seuil < 1), seuil = 0.10; end
x = x_cm(:); u = u_axe(:);
val = isfinite(x) & isfinite(u) & u > 0 & x > 0;
x = x(val); u = u(val);
if numel(x) < 10, return; end
[umax, im] = max(u);
if ~isfinite(umax) || umax <= 0, return; end
% Zone de décroissance : après le maximum, jusqu'au seuil de u_max
i1 = im + max(2, round(0.02 * numel(x)));
i2 = find(u >= seuil * umax, 1, 'last');
if isempty(i2) || i2 < i1, i2 = numel(x); end
i1 = min(i1, i2);
if i2 - i1 + 1 < 5, return; end
xf = x(i1:i2); uf = u(i1:i2);
span = xf(end) - xf(1);
if ~(span > 0), return; end
% Recherche de x0 : pour x0 fixé, u = A/(x - x0) se ramène à une régression
% linéaire par l'origine de 1/u en fonction de (x - x0).
obj = @(x0) residu_x0(xf, uf, x0);
lo = xf(1) - 100 * span - 100;
opts_fit = optimset('TolX', max(1e-6, 1e-5 * abs(lo)));
[x0f, rmin] = fminbnd(obj, lo, xf(1) - 1e-6, opts_fit);
if ~isfinite(x0f) || ~isfinite(rmin), return; end
z = xf - x0f;
if any(z <= 0), return; end
b = sum(z ./ uf) / sum(z .^ 2);
if ~(isfinite(b) && b > 0), return; end
A = 1 / b;
u_pred = A ./ z;
rel = sqrt(mean((u_pred - uf).^2)) / umax;
F.A = A; F.x0 = x0f; F.umax = umax; F.x_umax = x(im);
F.seuil = seuil; F.x_seuil = x0f + A / (seuil * umax);
F.x_fit = linspace(x(im), max(x(end), F.x_seuil), 400);
F.u_fit = A ./ (F.x_fit - x0f);
F.u_fit(~isfinite(F.u_fit) | F.u_fit > 2 * umax | F.u_fit < 0) = NaN;
F.ok = isfinite(A) && isfinite(x0f) && x0f < xf(1) && rel < 0.25;
end

function r = residu_x0(x, u, x0)
z = x - x0;
if any(z <= 0), r = inf; return; end
y = 1 ./ u;
b = sum(z .* y) / sum(z .^ 2);
if ~(isfinite(b) && b > 0), r = inf; return; end
r = sqrt(mean((y - b * z) .^ 2));
end
