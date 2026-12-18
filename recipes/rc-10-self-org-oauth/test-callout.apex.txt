HttpRequest r = new HttpRequest();
r.setEndpoint('callout:SelfOrgNC/services/data/v62.0/limits');
r.setMethod('GET');
try { HttpResponse s = new Http().send(r); System.debug('STATUS=' + s.getStatusCode() + ' BODY=' + s.getBody().left(150)); }
catch (Exception e) { System.debug('ERR=' + e.getMessage()); }
